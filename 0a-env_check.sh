#!/usr/bin/env bash
set -euo pipefail

missing=0

check_group() {
    local label="$1"
    shift
    printf '=== %s ===
' "$label"
    local cmd path
    for cmd in "$@"; do
        if path=$(command -v "$cmd" 2>/dev/null); then
            printf '  [OK]      %-16s %s
' "$cmd" "$path"
        else
            printf '  [MISSING] %-16s not found on PATH
' "$cmd"
            missing=$((missing + 1))
        fi
    done
    printf '
'
}

check_group "JDK (Oracle / Adoptium)" java keytool
check_group "Android SDK Build-Tools" aapt2 zipalign apksigner.bat
check_group "Android SDK Platform-Tools" adb
check_group "Apktool (Windows)" apktool.bat
check_group "Git Bash / MSYS2 Built-ins" awk grep sed unzip cygpath

printf '=== VERSIONS ===
'
if command -v java >/dev/null 2>&1; then
    printf '  java:          %s
' "$(java -version 2>&1 | head -n 1 | tr -d '')"
fi
if command -v apktool.bat >/dev/null 2>&1; then
    printf '  apktool.bat:   %s
' "$(apktool.bat --version 2>/dev/null | head -n 1 | tr -d '')"
fi
if command -v apksigner.bat >/dev/null 2>&1; then
    printf '  apksigner.bat: %s
' "$(apksigner.bat --version 2>/dev/null | head -n 1 | tr -d '')"
fi
if command -v adb >/dev/null 2>&1; then
    printf '  adb:           %s
' "$(adb --version 2>/dev/null | head -n 1 | tr -d '')"
fi

if [[ "$missing" -gt 0 ]]; then
    printf '
Result: %d required tool(s) missing from PATH.
' "$missing" >&2
    exit 1
fi

printf '
Result: all required tools found.
'
