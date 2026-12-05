#!/usr/bin/env bash
set -uo pipefail

decoded="${1:-./google-play-music-8-26-8771-1-t}"
decoded="${decoded%/}"
mkdir -p "./dumps"
out_file="./dumps/5-gms_and_fcm.txt"

{
    printf '=== 1. BaseGmsClient.getRemoteService ===\n'
    f=$(find "$decoded"/smali* -type f -path '*/gms/common/internal/BaseGmsClient.smali' | head -n 1)
    printf 'File: %s\n' "${f:-missing}"
    if [[ -n "$f" ]]; then
        PAT='getRemoteService\(' awk '
            /^\.method / && $0 ~ ("[[:space:]]" ENVIRON["PAT"]) { in_m=1 }
            in_m { printf "%5d: %s\n", NR, $0 }
            in_m && /^\.end method/ { in_m=0; print "" }
        ' "$f"
    fi

    printf '=== 2. GoogleApiClientConnecting$WorkerThreadTask ===\n'
    f=$(find "$decoded"/smali* -type f -name 'GoogleApiClientConnecting$WorkerThreadTask.smali' | head -n 1)
    printf 'File: %s\n' "${f:-missing}"
    [[ -n "$f" ]] && nl -ba "$f"

    printf '\n=== 3. AWARENESS CLASSES & CALLERS ===\n'
    find "$decoded"/smali* -type f -path '*/music/awareness/*.smali' | sort || true
    printf '\nCallers of com/google/android/music/awareness/:\n'
    grep -rn 'com/google/android/music/awareness/' "$decoded"/smali* | grep -v '/music/awareness/' || true

    printf '\n=== 4. FCM PLUGIN & WORKER ===\n'
    for cname in 'FcmPlugin.smali' 'FcmRegistrationWorker.smali'; do
        f=$(find "$decoded"/smali* -type f -name "$cname" | head -n 1)
        printf '\nFile: %s\n' "${f:-missing ($cname)}"
        [[ -n "$f" ]] && nl -ba "$f"
    done

    printf '\n=== 5. MediaList.smali AROUND LINE 887 ===\n'
    nl -ba "$decoded/smali_classes2/com/google/android/music/medialist/MediaList.smali" | sed -n '875,905p'
} >"$out_file"

printf 'Saved %s (%s lines)\n' "$out_file" "$(wc -l <"$out_file")"
