#!/usr/bin/env bash
set -euo pipefail

wait_sec="${1:-10}"
pkg="${PKG:-com.nishutheintrovert.playmusic}"
activity="${ACTIVITY:-com.android.music.activitymanagement.TopLevelActivity}"
out_file="./dumps/8-crash_log.txt"

if ! [[ "$wait_sec" =~ ^[0-9]+$ ]]; then
    printf 'Usage: %s [wait_seconds]
' "$0" >&2
    exit 1
fi

adb get-state >/dev/null
mkdir -p "./dumps"

printf 'Clearing logcat and launching %s/%s...
' "$pkg" "$activity"
adb logcat -c
adb shell am start -n "${pkg}/${activity}" >/dev/null

printf 'Waiting %ss to capture runtime logs...
' "$wait_sec"
sleep "$wait_sec"

{
    printf '=== FATAL / CRASH / AM LOGS ===
'
    adb logcat -d -s AndroidRuntime:E ActivityManager:W ActivityManager:E System.err:W
    printf '
=== APP-SCOPED LOGS ===
'
    adb logcat -d | grep -iE -C 3 'nishutheintrovert|MusicHomeActivity|MusicPreferences|ContentProvider|Lockout|VerifyError|ClassNotFound|NoClassDef' || true
} >"$out_file"

fatal_count=$(grep -c 'FATAL EXCEPTION' "$out_file" || true)
line_count=$(wc -l <"$out_file")
printf 'Saved %s (%s lines, %s FATAL EXCEPTION match(es))
' "$out_file" "$line_count" "$fatal_count"
