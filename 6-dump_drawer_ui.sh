#!/usr/bin/env bash
set -euo pipefail

decoded="${1:-./google-play-music-8-26-8771-1-t}"
decoded="${decoded%/}"
mkdir -p "./dumps"
out_file="./dumps/6-drawer_ui.txt"

{
    printf '=== 1. LAYOUTS REFERENCING PlayDrawerLayout ===\n'
    grep -rn 'PlayDrawerLayout' "$decoded/res"/layout* || true

    printf '\n=== 2. DRAWER LAYOUT XML FILES ===\n'
    while IFS= read -r f; do
        printf '\n-- %s --\n' "$f"
        cat "$f"
    done < <(find "$decoded/res" -type f -iname '*drawer*.xml' | sort)

    printf '\n=== 3. DRAWER & STATUS BAR DIMENS ===\n'
    grep -niE 'drawer|status_bar' "$decoded/res/values/dimens.xml" || true

    printf '\n=== 4. PlayDrawerLayout INSET & PADDING HOOKS ===\n'
    f="$decoded/smali_classes2/com/google/android/play/drawer/PlayDrawerLayout.smali"
    grep -nE '^\.method |Padding|Insets|fitsSystemWindows|StatusBar|mDrawerRoot|mDrawerList' "$f" || true

    printf '\n=== 5. DRAWER ADAPTER HEADER LOGIC ===\n'
    for f in \
        "$decoded/smali_classes2/com/google/android/play/drawer/PlayDrawerListViewAdapter.smali" \
        "$decoded/smali_classes2/com/google/android/play/drawer/PlayDrawerRecyclerViewAdapter.smali"; do
        if [[ -f "$f" ]]; then
            printf '\n-- %s --\n' "$f"
            grep -nE '^\.method |Profile|Padding|mShowProfile|mHasProfile|Header' "$f" | head -n 60 || true
        fi
    done
} >"$out_file"

printf 'Saved %s (%s lines)\n' "$out_file" "$(wc -l <"$out_file")"
