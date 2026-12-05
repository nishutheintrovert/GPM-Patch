#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
    printf 'Usage: %s <decoded_dir>\n' "$0" >&2
    exit 1
fi

decoded_dir="${1%/}"
mkdir -p "./dumps"
out_file="./dumps/2-targets.txt"
public_xml="$decoded_dir/res/values/public.xml"
strings_xml="$decoded_dir/res/values/strings.xml"

shopt -s nullglob
smali_dirs=("$decoded_dir"/smali*)
shopt -u nullglob

if [[ ! -f "$public_xml" || ${#smali_dirs[@]} -eq 0 ]]; then
    printf 'Error: %s does not look like an apktool-decoded directory\n' "$decoded_dir" >&2
    exit 1
fi

get_pub_id() {
    local res_type="$1"
    local res_name="$2"
    grep -E "type=\"${res_type}\"[[:space:]]+name=\"${res_name}\"" "$public_xml" \
        | sed -n 's/.*id="\(0x[0-9a-fA-F]*\)".*/\1/p' \
        | head -n 1 || true
}

search_res_and_smali() {
    local res_type="$1"
    local res_name="$2"
    local hex_id
    hex_id=$(get_pub_id "$res_type" "$res_name")
    printf '\n-- %s/%s (ID: %s) --\n' "$res_type" "$res_name" "${hex_id:-not found}"
    grep -rn "$res_name" "$decoded_dir/res" "${smali_dirs[@]}" 2>/dev/null \
        | grep -vE '(res/values.*/(strings|public)\.xml|R\$[a-z]+\.smali)' || true
    if [[ -n "$hex_id" ]]; then
        grep -rni "$hex_id" "${smali_dirs[@]}" 2>/dev/null \
            | grep -v 'R\$[a-z]*\.smali' || true
    fi
}

{
    printf '=== 1. APKTOOL.YML & APP LABELS ===\n'
    head -n 40 "$decoded_dir/apktool.yml" || true
    printf '\nApp / launcher name strings:\n'
    grep -nE 'name="(app_name|launcher_name)"' "$strings_xml" || true

    printf '\n=== 2. PACKAGE & AUTHORITY RENAME TARGETS ===\n'
    printf '\n-- Exact package & provider strings in smali --\n'
    grep -rnE '"com\.google\.android\.music"|android\.resource://com\.google\.android\.music/|com\.google\.android\.music\.(ConfigContent|MusicContent|PublicContent)' "${smali_dirs[@]}" 2>/dev/null || true

    printf '\n-- com.google.android.music references in res/ --\n'
    grep -rn 'com\.google\.android\.music' "$decoded_dir/res" 2>/dev/null || true

    for xml_rel in res/xml/shortcuts.xml res/xml/syncadapter.xml; do
        printf '\n-- %s --\n' "$xml_rel"
        if [[ -f "$decoded_dir/$xml_rel" ]]; then
            cat "$decoded_dir/$xml_rel"
        else
            printf '<missing>\n'
        fi
    done

    printf '\n=== 3. SERVER ERROR & STARTUP ROUTING ===\n'
    search_res_and_smali "string" "setup_server_failure_body"
    search_res_and_smali "string" "setup_server_failure_title"

    printf '\n-- Tutorial smali files --\n'
    find "${smali_dirs[@]}" -type f -path '*/ui/tutorial/*.smali' | sort || true

    printf '\n-- References to TutorialLaunchActivity / TutorialSelectAccountActivity --\n'
    grep -rnE 'TutorialLaunchActivity|TutorialSelectAccountActivity|SELECT_ACCOUNT' "${smali_dirs[@]}" 2>/dev/null || true

    printf '\n-- Key startup class methods --\n'
    for target in \
        'com/google/android/music/ui/HomeActivity.smali' \
        'com/google/android/music/ui/tutorial/TutorialLaunchActivity.smali' \
        'com/google/android/music/ui/tutorial/TutorialSelectAccountActivity.smali'; do
        for sdir in "${smali_dirs[@]}"; do
            if [[ -f "$sdir/$target" ]]; then
                printf '\nFile: %s/%s\n' "$sdir" "$target"
                grep -nE '^\.method ' "$sdir/$target" || true
            fi
        done
    done

    printf '\n=== 4. MUSIC SETTINGS XML & HANDLERS ===\n'
    printf '\n-- res/xml/music_settings.xml --\n'
    cat "$decoded_dir/res/xml/music_settings.xml" || true

    printf '\n-- Settings smali files --\n'
    find "${smali_dirs[@]}" -type f -path '*/ui/settings/*.smali' | sort || true

    search_res_and_smali "xml" "music_settings"
    search_res_and_smali "string" "delete_my_library_setting_key"
    search_res_and_smali "string" "account_settings_key"

    printf '\n=== 5. NAVIGATION DRAWER & YTM TRANSFER ===\n'
    printf '\n-- res/menu files --\n'
    if [[ -d "$decoded_dir/res/menu" ]]; then
        ls -1 "$decoded_dir/res/menu"
    else
        printf '<none>\n'
    fi

    search_res_and_smali "string" "menu_transfer"

    printf '\n-- Drawer / nav string candidates --\n'
    grep -nE '>(Listen Now|Music library|Downloaded only|Top charts|Podcasts|Browse stations|Shop|Home|Recents|Playlists)<' "$strings_xml" || true

    printf '\n-- Navigation smali files --\n'
    find "${smali_dirs[@]}" -type f \( -path '*/ui/navigation/*.smali' -o -iname '*drawer*.smali' \) | sort || true
} >"$out_file"

printf 'Saved %s (%s lines)\n' "$out_file" "$(wc -l <"$out_file")"
