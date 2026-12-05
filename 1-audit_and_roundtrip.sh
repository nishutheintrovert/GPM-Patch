#!/usr/bin/env bash
set -euo pipefail

run_build=0
args=()
for arg in "$@"; do
    case "$arg" in
        --build)
            run_build=1
            ;;
        *)
            args+=("$arg")
            ;;
    esac
done

if [[ ${#args[@]} -lt 1 ]]; then
    printf 'Usage: %s [--build] <decoded_dir> [keystore_path] [key_alias]\n' "$0" >&2
    exit 1
fi

decoded_dir="${args[0]%/}"
keystore="${args[1]:-./playmusic.jks}"
key_alias="${args[2]:-playmusic}"
mkdir -p "./dumps"
report_file="./dumps/1-audit_report.txt"
out_dir="./stage1_out"

manifest="$decoded_dir/AndroidManifest.xml"
strings_xml="$decoded_dir/res/values/strings.xml"
public_xml="$decoded_dir/res/values/public.xml"
apktool_yml="$decoded_dir/apktool.yml"

for required in "$manifest" "$strings_xml" "$public_xml"; do
    if [[ ! -f "$required" ]]; then
        printf 'Error: missing %s (verify the folder was decoded with `apktool.bat d <apk>`)\n' "$required" >&2
        exit 1
    fi
done

shopt -s nullglob
smali_dirs=("$decoded_dir"/smali*)
shopt -u nullglob

if [[ ${#smali_dirs[@]} -eq 0 ]]; then
    printf 'Error: no smali directories found under %s\n' "$decoded_dir" >&2
    exit 1
fi

{
    printf '=== 1. APKTOOL.YML SUMMARY ===\n'
    if [[ -f "$apktool_yml" ]]; then
        grep -E '^(apkFileName|minSdkVersion|targetSdkVersion|versionCode|versionName|renameManifestPackage):|^[[:space:]]+(minSdkVersion|targetSdkVersion|versionCode|versionName|renameManifestPackage):' "$apktool_yml" || true
    fi

    printf '\n=== 2. MANIFEST PACKAGE, PROVIDERS & PERMISSIONS ===\n'
    grep -nE 'package=|android:authorities=|<permission[[:space:]]|com\.google\.android\.music' "$manifest" || true

    printf '\n=== 3. LAUNCHER ACTIVITY ===\n'
    grep -n -B 6 -A 2 'android.intent.category.LAUNCHER' "$manifest" || true

    printf '\n=== 4. SERVER ERROR STRING & SMALI REFERENCES ===\n'
    err_matches=$(grep -niE 'unable to connect to the server|Server error' "$strings_xml" || true)
    printf '%s\n' "${err_matches:-<no matches>}"

    if [[ -n "$err_matches" ]]; then
        while IFS= read -r str_name; do
            [[ -z "$str_name" ]] && continue
            hex_id=$(grep -E "type=\"string\"[[:space:]]+name=\"${str_name}\"" "$public_xml" | sed -n 's/.*id="\(0x[0-9a-fA-F]*\)".*/\1/p' | head -n 1 || true)
            printf '\n-- String: %s (ID: %s) --\n' "$str_name" "${hex_id:-not found}"
            if [[ -n "$hex_id" ]]; then
                grep -rn "$hex_id" "${smali_dirs[@]}" || printf '  <no direct hex match in smali>\n'
            fi
        done < <(printf '%s\n' "$err_matches" | sed -n 's/.*name="\([^"]*\)".*/\1/p' | sort -u)
    fi

    printf '\n=== 5. SHUTDOWN / YTM MIGRATION / EXPORT STRINGS ===\n'
    grep -niE 'no longer available|shutting down|transfer.*youtube music|youtube music.*transfer|export.*playlist' "$strings_xml" | head -n 30 || true

    printf '\n=== 6. SETTINGS & MENU XML TARGETS ===\n'
    printf 'res/xml files:\n'
    if [[ -d "$decoded_dir/res/xml" ]]; then
        ls -1 "$decoded_dir/res/xml"
    else
        printf '  <none>\n'
    fi

    settings_strings=$(grep -niE 'Delete my library|Tap to choose account|Manage Play Music history|Allow external devices|Show album art on lock screen|Export local playlists' "$strings_xml" || true)
    printf '\nMatched Settings strings:\n%s\n' "${settings_strings:-<no matches>}"

    if [[ -n "$settings_strings" ]]; then
        printf '\nXML files referencing those Settings strings:\n'
        while IFS= read -r str_name; do
            [[ -z "$str_name" ]] && continue
            grep -rn "@string/${str_name}" "$decoded_dir/res/xml" "$decoded_dir/res/menu" "$decoded_dir/res/layout" 2>/dev/null || true
        done < <(printf '%s\n' "$settings_strings" | sed -n 's/.*name="\([^"]*\)".*/\1/p' | sort -u)
    fi

    printf '\n=== 7. HARDCODED PACKAGE / AUTHORITY STRINGS IN SMALI ===\n'
    printf 'Unique literal strings containing com.google.android.music:\n'
    grep -rohE '"[^"]*com\.google\.android\.music[^"]*"' "${smali_dirs[@]}" 2>/dev/null | sort -u || true

    printf '\nUnique content:// URIs in smali:\n'
    grep -rohE 'content://[^"]+' "${smali_dirs[@]}" 2>/dev/null | sort -u || true
} | tee "$report_file"

if [[ "$run_build" != "1" ]]; then
    printf '\nReport saved to: %s\n' "$report_file"
    printf 'Skipping round-trip build test. Re-run with --build to verify apktool/zipalign/apksigner.\n'
    exit 0
fi

printf '\n=== 8. UNMODIFIED ROUND-TRIP BUILD TEST ===\n'
mkdir -p "$out_dir"
out_unsigned="$out_dir/roundtrip_unsigned.apk"
out_aligned="$out_dir/roundtrip_aligned.apk"
out_signed="$out_dir/roundtrip_signed.apk"
rm -f "$out_unsigned" "$out_aligned" "$out_signed"

win_dir=$(cygpath -w "$decoded_dir")
win_unsigned=$(cygpath -w "$out_unsigned")
win_aligned=$(cygpath -w "$out_aligned")
win_signed=$(cygpath -w "$out_signed")

if ! apktool.bat b "$win_dir" -o "$win_unsigned"; then
    printf '\nBuild failed. If this is a JDK 27 error, retry with:\n' >&2
    printf '  JAVA_HOME="/c/Program Files/Eclipse Adoptium/jdk-21.0.6.7-hotspot" PATH="$JAVA_HOME/bin:$PATH" %s "%s"\n' "$0" "$decoded_dir" >&2
    exit 1
fi

zipalign -f -p 4 "$out_unsigned" "$out_aligned"

if [[ -f "$keystore" ]]; then
    win_ks=$(cygpath -w "$keystore")
    if [[ -z "${KS_PASS:-}" ]]; then
        read -rsp "Keystore password ($keystore): " KS_PASS
        printf '\n'
    fi
    export KS_PASS
    apksigner.bat sign \
        --ks "$win_ks" \
        --ks-key-alias "$key_alias" \
        --ks-pass env:KS_PASS \
        --out "$win_signed" \
        "$win_aligned"
    unset KS_PASS

    apksigner.bat verify --print-certs "$win_signed"
    printf '\nRound-trip OK: %s\n' "$out_signed"
else
    printf '\nKeystore not found at %s (skipping sign step). Aligned APK: %s\n' "$keystore" "$out_aligned"
fi

printf 'Report saved to: %s\n' "$report_file"
