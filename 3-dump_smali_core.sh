#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
    printf 'Usage: %s <decoded_dir>\n' "$0" >&2
    exit 1
fi

decoded_dir="${1%/}"
mkdir -p "./dumps"
out_file="./dumps/3-smali_core.txt"

shopt -s nullglob
smali_dirs=("$decoded_dir"/smali*)
shopt -u nullglob

dump_context() {
    local file="$1"
    local line="$2"
    local radius="${3:-8}"
    local start=$(( line > radius ? line - radius : 1 ))
    local end=$(( line + radius ))
    printf '\n-- %s (lines %d-%d) --\n' "$file" "$start" "$end"
    if [[ -f "$file" ]]; then
        nl -ba "$file" | sed -n "${start},${end}p"
    else
        printf '<missing>\n'
    fi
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

{
    printf '=== 1. MANIFEST & RESOURCE RENAME EDGE CHECKS ===\n'
    printf '\n-- Relative android:name / targetActivity in AndroidManifest.xml --\n'
    grep -nE 'android:(name|targetActivity)="\.' "$decoded_dir/AndroidManifest.xml" || printf '<none>\n'

    printf '\n-- Hardcoded XML namespace refs in res/ --\n'
    grep -rn 'schemas.android.com/apk/res/com.google.android.music' "$decoded_dir/res" 2>/dev/null || printf '<none>\n'

    printf '\n=== 2. EXACT "com.google.android.music" SMALI CALL SITES ===\n'
    dump_context "$decoded_dir/smali/com/google/android/music/api/WhitelistManager.smali" 227 8
    dump_context "$decoded_dir/smali/com/google/android/music/api/WhitelistManager.smali" 663 8
    dump_context "$decoded_dir/smali/com/google/android/music/api/WhitelistManager.smali" 1249 8
    dump_context "$decoded_dir/smali/com/google/android/music/browse/EntityBrowserSource.smali" 839 10
    dump_context "$decoded_dir/smali_classes2/com/google/android/music/playback2/MusicPlaybackService.smali" 3596 10
    dump_context "$decoded_dir/smali_classes2/com/google/android/music/store/SearchManagerHandler.smali" 263 8

    printf '\n-- Full LockoutPlugin.smali --\n'
    if [[ -f "$decoded_dir/smali/com/google/android/music/plugins/LockoutPlugin.smali" ]]; then
        nl -ba "$decoded_dir/smali/com/google/android/music/plugins/LockoutPlugin.smali"
    else
        printf '<missing>\n'
    fi

    printf '\n=== 3. STARTUP & TUTORIAL LAUNCH TRIGGERS ===\n'
    printf '\n-- Callers of startTutorialLaunchActivity / getTutorialLaunchActivityIntent / isTutorialViewed --\n'
    grep -rnE 'startTutorialLaunchActivity|getTutorialLaunchActivityIntent|isTutorialViewed|hasValidAccount|shouldShowTutorial' "${smali_dirs[@]}" 2>/dev/null || true

    printf '\n-- HomeActivity superclass & startup methods --\n'
    head -n 10 "$decoded_dir/smali_classes2/com/google/android/music/ui/HomeActivity.smali" || true
    dump_method "$decoded_dir/smali_classes2/com/google/android/music/ui/HomeActivity.smali" 'onCreate\('
    dump_method "$decoded_dir/smali_classes2/com/google/android/music/ui/HomeActivity.smali" 'onStart\('
    dump_method "$decoded_dir/smali_classes2/com/google/android/music/ui/HomeActivity.smali" 'updateUIStateIfNeeded\('

    printf '\n-- TutorialLaunchActivity key methods --\n'
    dump_method "$decoded_dir/smali_classes2/com/google/android/music/ui/tutorial/TutorialLaunchActivity.smali" 'onCreate\('
    dump_method "$decoded_dir/smali_classes2/com/google/android/music/ui/tutorial/TutorialLaunchActivity.smali" 'checkAccount\('
    dump_method "$decoded_dir/smali_classes2/com/google/android/music/ui/tutorial/TutorialLaunchActivity.smali" 'onAccountSelectError\('
    dump_method "$decoded_dir/smali_classes2/com/google/android/music/ui/tutorial/TutorialLaunchActivity.smali" 'initTutorial\('

    printf '\n=== 4. MUSIC SETTINGS ACTIVITY METHODS & HIDING LOGIC ===\n'
    settings_smali="$decoded_dir/smali_classes2/com/google/android/music/ui/settings/MusicSettingsActivity.smali"
    printf '\n-- All method signatures in MusicSettingsActivity.smali --\n'
    grep -nE '^\.method ' "$settings_smali" || true

    printf '\n-- Category & removePreference lines in MusicSettingsActivity.smali --\n'
    grep -nE 'removePreference|settings_catergory_|settings_category_|delete_my_library_setting_key|account_settings_key|settings_playlist_export_key' "$settings_smali" || true

    dump_method "$settings_smali" 'onCreate\('
    dump_method "$settings_smali" 'onResume\('

    printf '\n=== 5. NAVIGATION DRAWER (HomeMenuScreens.smali) ===\n'
    hms="$decoded_dir/smali_classes2/com/google/android/music/ui/HomeMenuScreens.smali"
    if [[ -f "$hms" ]]; then
        printf 'Total lines: %s\n' "$(wc -l <"$hms")"
        nl -ba "$hms" | head -n 450
    else
        printf '<missing>\n'
    fi
} >"$out_file"

printf 'Saved %s (%s lines)\n' "$out_file" "$(wc -l <"$out_file")"
