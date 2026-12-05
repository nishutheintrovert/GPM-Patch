#!/usr/bin/env bash
set -euo pipefail

adb get-state >/dev/null

model=$(adb shell getprop ro.product.model | tr -d '\r')
device=$(adb shell getprop ro.product.device | tr -d '\r')
android_ver=$(adb shell getprop ro.build.version.release | tr -d '\r')
sdk=$(adb shell getprop ro.build.version.sdk | tr -d '\r')
abilist=$(adb shell getprop ro.product.cpu.abilist | tr -d '\r')
page_size=$(adb shell getconf PAGE_SIZE 2>/dev/null | tr -d '\r' || true)

case "$page_size" in
    4096)
        page_label="4096 (4 KB)"
        ;;
    16384)
        page_label="16384 (16 KB)"
        ;;
    "")
        page_label="unknown (getconf unavailable)"
        ;;
    *)
        page_label="$page_size bytes"
        ;;
esac

printf 'Model:        %s (%s)\n' "$model" "$device"
printf 'Android:      %s (SDK %s)\n' "$android_ver" "$sdk"
printf 'CPU ABIs:     %s\n' "$abilist"
printf 'Page size:    %s\n' "$page_label"
