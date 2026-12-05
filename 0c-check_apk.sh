#!/usr/bin/env bash

# ./check_apk.sh ./com.google.android.music/music-20/*.apk ./com.google.android.music/music-21/*.apk ./com.google.android.music/music-26/*.apk
set -euo pipefail

if [[ $# -eq 0 ]]; then
    printf 'Usage: %s <apk1> [apk2 ...]\n' "$0" >&2
    exit 1
fi

for apk in "$@"; do
    printf '=== %s ===\n' "$apk"
    if [[ ! -f "$apk" ]]; then
        printf 'Error: file not found\n\n' >&2
        continue
    fi

    size=$(du -h "$apk" | cut -f1)
    entries=$(unzip -l "$apk" | awk '$1 ~ /^[0-9]+$/ && NF >= 4 { $1=$2=$3=""; sub(/^[[:space:]]+/, ""); print }')

    dex_files=$(printf '%s\n' "$entries" | grep -E '^classes[0-9]*\.dex$' || true)
    so_files=$(printf '%s\n' "$entries" | grep -E '^lib/.*\.so$' || true)

    printf 'Size:     %s\n' "$size"

    if [[ -n "$dex_files" ]]; then
        printf 'DEX:      %s\n' "$(printf '%s\n' "$dex_files" | paste -sd ',' -)"
    else
        printf 'DEX:      NONE (odexed / cannot run standalone)\n'
    fi

    if [[ -n "$so_files" ]]; then
        abis=$(printf '%s\n' "$so_files" | cut -d'/' -f2 | sort -u | paste -sd ',' -)
        printf 'ABIs:     %s\n' "$abis"
        printf 'Libs:\n'
        printf '%s\n' "$so_files" | sed 's/^/  /'
    else
        printf 'ABIs:     noarch (no .so libs - 64-bit & 16 KB page safe)\n'
    fi

    if command -v aapt2 >/dev/null 2>&1; then
        aapt2 dump badging "$apk" 2>/dev/null | grep -E '^(package:|sdkVersion:|targetSdkVersion:)' || true
    elif command -v aapt >/dev/null 2>&1; then
        aapt dump badging "$apk" 2>/dev/null | grep -E '^(package:|sdkVersion:|targetSdkVersion:)' || true
    fi

    printf '\n'
done
