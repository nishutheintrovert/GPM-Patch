#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
    printf 'Usage: %s <decoded_dir>\n' "$0" >&2
    exit 1
fi

decoded_dir="${1%/}"
mkdir -p "./dumps"
out_file="./dumps/4-smali_hooks.txt"

shopt -s nullglob
smali_dirs=("$decoded_dir"/smali*)
shopt -u nullglob

if [[ ! -f "$decoded_dir/AndroidManifest.xml" || ${#smali_dirs[@]} -eq 0 ]]; then
    printf 'Error: %s does not look like an apktool-decoded directory\n' "$decoded_dir" >&2
    exit 1
fi

find_smali() {
    local rel="$1"
    local d
    for d in "${smali_dirs[@]}"; do
        if [[ -f "$d/$rel" ]]; then
            printf '%s\n' "$d/$rel"
            return 0
        fi
    done
    return 1
}

dump_method() {
    local file="$1"
    local pattern="$2"
    printf '\n-- %s :: %s --\n' "$file" "$pattern"
    if [[ ! -f "$file" ]]; then
        printf '<missing>\n'
        return
    fi
    PAT="$pattern" awk '
        /^\.method / && $0 ~ ("[[:space:]]" ENVIRON["PAT"]) { in_m=1 }
        in_m { printf "%5d: %s\n", NR, $0 }
        in_m && /^\.end method/ { in_m=0; print "" }
    ' "$file"
}

dump_full() {
    local rel="$1"
    local f
    if f=$(find_smali "$rel"); then
        printf '\n-- FULL: %s (%s lines) --\n' "$f" "$(wc -l <"$f")"
        nl -ba "$f"
    else
        printf '\n-- FULL: %s --\n<missing>\n' "$rel"
    fi
}

{
    printf '=== 1. TUTORIAL BYPASS & HOME SCREEN ===\n'
    if f=$(find_smali "com/google/android/music/ui/tutorial/TutorialUtils.smali"); then
        dump_method "$f" 'launchTutorialOnStartupIfNeeded\('
        dump_method "$f" 'finishTutorialPermanently\('
    fi

    dump_full "com/google/android/music/ui/HomeActivity\$Screen.smali"
    dump_full "com/google/android/music/NautilusStatus.smali"

    printf '\n=== 2. FEATURE FLAGS ===\n'
    if f=$(find_smali "com/google/android/music/Feature.smali"); then
        dump_method "$f" 'isLockoutEnabled\('
        dump_method "$f" 'isTransferInMenuEnabled\('
        dump_method "$f" 'isPlaylistExportInSettingsEnabled\('
        dump_method "$f" 'isSleepTimerEnabled\('
    else
        printf '<Feature.smali not found>\n'
    fi

    printf '\n=== 3. MUSIC SETTINGS VISIBILITY HOOKS ===\n'
    if f=$(find_smali "com/google/android/music/ui/settings/MusicSettingsActivity.smali"); then
        printf '\n-- Category & Privacy references in MusicSettingsActivity.smali --\n'
        grep -nE 'privacy_location|mPrivacy|mAccountCategory|mGeneralCategory|mDeveloperCategory|mDeleteMyLibraryScreen|mMyHistoryScreen|mExportPlaylistsScreen|mSleepTimerScreen' "$f" || true

        dump_method "$f" 'refreshUI\('
        dump_method "$f" 'showPreferencesForSideloadedUsers\('
    fi

    printf '\n=== 4. HOME MENU SCREENS (LINES 451-END) ===\n'
    if f=$(find_smali "com/google/android/music/ui/HomeMenuScreens.smali"); then
        nl -ba "$f" | sed -n '451,$p'
    fi

    printf '\n=== 5. MANIFEST PROVIDERS & SYNC ADAPTER ===\n'
    printf '\n-- AndroidManifest.xml (lines 368-425) --\n'
    nl -ba "$decoded_dir/AndroidManifest.xml" | sed -n '368,425p'
    printf '\n-- AndroidManifest.xml (lines 565-585) --\n'
    nl -ba "$decoded_dir/AndroidManifest.xml" | sed -n '565,585p'
} >"$out_file"

printf 'Saved %s (%s lines)\n' "$out_file" "$(wc -l <"$out_file")"
