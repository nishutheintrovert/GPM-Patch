#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
    printf 'Usage: %s <clean_decoded_dir> [keystore_path] [key_alias]\n' "$0" >&2
    exit 1
fi

src_dir="${1%/}"
keystore="${2:-./playmusic.jks}"
key_alias="${3:-playmusic}"

OLD_PKG="com.google.android.music"
NEW_PKG="com.nishutheintrovert.playmusic"
ENABLE_EXTRA_SETTINGS="${ENABLE_EXTRA_SETTINGS:-1}"

work_dir="./work_patched"
dist_dir="./dist"
out_unsigned="$dist_dir/playmusic-local-unsigned.apk"
out_aligned="$dist_dir/playmusic-local-aligned.apk"
out_signed="$dist_dir/playmusic-local-signed.apk"

if [[ ! -f "$src_dir/AndroidManifest.xml" || ! -d "$src_dir/smali" ]]; then
    printf 'Error: %s does not look like a decoded GPM directory\n' "$src_dir" >&2
    exit 1
fi

tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

replace_in_file() {
    local file="$1"
    local old="$2"
    local new="$3"
    local require_match="${4:-0}"
    local tmp="${file}.tmp"

    if [[ ! -f "$file" ]]; then
        printf 'Error: missing file %s\n' "$file" >&2
        exit 1
    fi

    OLD_STR="$old" NEW_STR="$new" REQ="$require_match" awk '
        BEGIN {
            old = ENVIRON["OLD_STR"]
            new = ENVIRON["NEW_STR"]
            req = ENVIRON["REQ"] + 0
            old_len = length(old)
            count = 0
        }
        {
            line = $0
            out = ""
            while ((idx = index(line, old)) > 0) {
                out = out substr(line, 1, idx - 1) new
                line = substr(line, idx + old_len)
                count++
            }
            print out line
        }
        END {
            if (req && count == 0) {
                printf("Error: literal [%s] not found in %s\n", old, FILENAME) > "/dev/stderr"
                exit 2
            }
        }
    ' "$file" >"$tmp"

    mv "$tmp" "$file"
}

replace_smali_method() {
    local file="$1"
    local header="$2"
    local body_file="$3"
    local tmp="${file}.tmp"

    if [[ ! -f "$file" ]]; then
        printf 'Error: missing smali file %s\n' "$file" >&2
        exit 1
    fi

    HDR="$header" BODY="$body_file" awk '
        BEGIN {
            hdr = ENVIRON["HDR"]
            body_file = ENVIRON["BODY"]
            in_m = 0
            replaced = 0
        }
        {
            line = $0
            sub(/\r$/, "", line)
        }
        !in_m && line == hdr {
            in_m = 1
            replaced++
            while ((getline b < body_file) > 0) {
                print b
            }
            close(body_file)
            next
        }
        in_m && line == ".end method" {
            in_m = 0
            next
        }
        !in_m {
            print line
        }
        END {
            if (replaced != 1) {
                printf("Error: expected 1 match for [%s] in %s, found %d\n", hdr, FILENAME, replaced) > "/dev/stderr"
                exit 2
            }
        }
    ' "$file" >"$tmp"

    mv "$tmp" "$file"
}

printf '=== 1. PREPARING CLEAN WORKSPACE ===\n'
rm -rf "$work_dir"
cp -a "$src_dir" "$work_dir"
mkdir -p "$dist_dir"

printf '=== 2. RENAMING PACKAGE & PROVIDER AUTHORITIES ===\n'
manifest="$work_dir/AndroidManifest.xml"
replace_in_file "$manifest" "package=\"${OLD_PKG}\"" "package=\"${NEW_PKG}\"" 1
replace_in_file "$manifest" "android:taskAffinity=\"${OLD_PKG}.task\"" "android:taskAffinity=\"${NEW_PKG}.task\"" 1
replace_in_file "$manifest" "android:host=\"${OLD_PKG}\"" "android:host=\"${NEW_PKG}\"" 1
replace_in_file "$manifest" "android:authorities=\"${OLD_PKG}." "android:authorities=\"${NEW_PKG}." 1

replace_in_file "$work_dir/res/xml/searchable.xml" "android:searchSuggestAuthority=\"${OLD_PKG}.MusicContent\"" "android:searchSuggestAuthority=\"${NEW_PKG}.MusicContent\"" 1
replace_in_file "$work_dir/res/xml/syncadapter.xml" "android:contentAuthority=\"${OLD_PKG}.MusicContent\"" "android:contentAuthority=\"${NEW_PKG}.MusicContent\"" 1
replace_in_file "$work_dir/res/xml/wearable_app_desc.xml" "package=\"${OLD_PKG}\"" "package=\"${NEW_PKG}\"" 1

for sc_xml in "$work_dir/res/xml/shortcuts.xml" "$work_dir/res/xml-v22/shortcuts.xml"; do
    if [[ -f "$sc_xml" ]]; then
        replace_in_file "$sc_xml" "android:targetPackage=\"${OLD_PKG}\"" "android:targetPackage=\"${NEW_PKG}\"" 1
        replace_in_file "$sc_xml" 'android:icon="@drawable/ic_shortcut_ifl" android:enabled="true"' 'android:icon="@drawable/ic_shortcut_ifl" android:enabled="false"' 1
    fi
done

shopt -s nullglob
smali_dirs=("$work_dir"/smali*)
shopt -u nullglob

for literal_suffix in \
    ".MusicContent\"" \
    ".ConfigContent\"" \
    ".PublicContent\""; do
    while IFS= read -r f; do
        [[ -z "$f" ]] && continue
        replace_in_file "$f" "${OLD_PKG}${literal_suffix}" "${NEW_PKG}${literal_suffix}" 1
    done < <(grep -rlF "${OLD_PKG}${literal_suffix}" "${smali_dirs[@]}" || true)
done

while IFS= read -r f; do
    [[ -z "$f" ]] && continue
    replace_in_file "$f" "android.resource://${OLD_PKG}/" "android.resource://${NEW_PKG}/" 1
done < <(grep -rlF "android.resource://${OLD_PKG}/" "${smali_dirs[@]}" || true)

for pkg_smali in \
    "$work_dir/smali/com/google/android/music/api/WhitelistManager.smali" \
    "$work_dir/smali/com/google/android/music/browse/EntityBrowserSource.smali" \
    "$work_dir/smali/com/google/android/music/plugins/LockoutPlugin.smali" \
    "$work_dir/smali_classes2/com/google/android/music/playback2/MusicPlaybackService.smali"; do
    replace_in_file "$pkg_smali" "\"${OLD_PKG}\"" "\"${NEW_PKG}\"" 1
done

printf '=== 3. BYPASSING SERVER ERROR & LOCKOUT KILL SWITCH ===\n'
cat >"$tmp_dir/tutorial_bypass.smali" <<'EOF'
.method public static launchTutorialOnStartupIfNeeded(Landroid/app/Activity;Lcom/google/android/music/preferences/MusicPreferences;Lcom/google/android/music/accountsetup/AccountSetupManager$OnAccountSetupSuccessCallback;)Z
    .locals 1

    if-eqz p1, :cond_0

    const/4 v0, 0x1

    invoke-virtual {p1, v0}, Lcom/google/android/music/preferences/MusicPreferences;->setTutorialViewed(Z)V

    :cond_0
    const/4 v0, 0x0

    return v0
.end method
EOF
replace_smali_method \
    "$work_dir/smali_classes2/com/google/android/music/ui/tutorial/TutorialUtils.smali" \
    '.method public static launchTutorialOnStartupIfNeeded(Landroid/app/Activity;Lcom/google/android/music/preferences/MusicPreferences;Lcom/google/android/music/accountsetup/AccountSetupManager$OnAccountSetupSuccessCallback;)Z' \
    "$tmp_dir/tutorial_bypass.smali"

feature_smali="$work_dir/smali/com/google/android/music/Feature.smali"

cat >"$tmp_dir/lockout_off.smali" <<'EOF'
.method public isLockoutEnabled(Landroid/content/Context;)Z
    .locals 1

    const/4 v0, 0x0

    return v0
.end method
EOF
replace_smali_method "$feature_smali" '.method public isLockoutEnabled(Landroid/content/Context;)Z' "$tmp_dir/lockout_off.smali"

cat >"$tmp_dir/transfer_off.smali" <<'EOF'
.method public isTransferInMenuEnabled(Landroid/content/Context;)Z
    .locals 1

    const/4 v0, 0x0

    return v0
.end method
EOF
replace_smali_method "$feature_smali" '.method public isTransferInMenuEnabled(Landroid/content/Context;)Z' "$tmp_dir/transfer_off.smali"

if [[ "$ENABLE_EXTRA_SETTINGS" == "1" ]]; then
    cat >"$tmp_dir/export_on.smali" <<'EOF'
.method public isPlaylistExportInSettingsEnabled(Landroid/content/Context;)Z
    .locals 1

    const/4 v0, 0x1

    return v0
.end method
EOF
    replace_smali_method "$feature_smali" '.method public isPlaylistExportInSettingsEnabled(Landroid/content/Context;)Z' "$tmp_dir/export_on.smali"

    cat >"$tmp_dir/sleep_on.smali" <<'EOF'
.method public isSleepTimerEnabled()Z
    .locals 1

    const/4 v0, 0x1

    return v0
.end method
EOF
    replace_smali_method "$feature_smali" '.method public isSleepTimerEnabled()Z' "$tmp_dir/sleep_on.smali"
fi

gms_smali="$work_dir/smali/com/google/android/gms/common/internal/BaseGmsClient.smali"
awk '
    BEGIN { in_m = 0; in_c2 = 0; patched = 0 }
    { line = $0; sub(/\r$/, "", line) }
    line == ".method public getRemoteService(Lcom/google/android/gms/common/internal/IAccountAccessor;Ljava/util/Set;)V" { in_m = 1 }
    in_m && line == "    :catch_2" { in_c2 = 1 }
    in_m && in_c2 && line == "    throw p1" {
        print "    goto :goto_2"
        in_c2 = 0
        patched++
        next
    }
    in_m && line == ".end method" { in_m = 0; in_c2 = 0 }
    { print line }
    END {
        if (patched != 1) {
            printf("Error: expected 1 SecurityException patch in BaseGmsClient.getRemoteService, patched %d\n", patched) > "/dev/stderr"
            exit 2
        }
    }
' "$gms_smali" > "${gms_smali}.tmp" && mv "${gms_smali}.tmp" "$gms_smali"

cat >"$tmp_dir/fcm_noop.smali" <<'EOF'
.method public onApplicationCreated(Landroid/app/Application;Lcom/google/android/music/plugins/framework/ApplicationLifecyclePlugin$AppProcess;)V
    .locals 0

    return-void
.end method
EOF
replace_smali_method \
    "$work_dir/smali/com/google/android/music/plugins/FcmPlugin.smali" \
    '.method public onApplicationCreated(Landroid/app/Application;Lcom/google/android/music/plugins/framework/ApplicationLifecyclePlugin$AppProcess;)V' \
    "$tmp_dir/fcm_noop.smali"

cat >"$tmp_dir/lockout_noop.smali" <<'EOF'
.method protected updateServiceEnabledState(Landroid/content/Context;)V
    .locals 0

    return-void
.end method
EOF
replace_smali_method \
    "$work_dir/smali/com/google/android/music/plugins/LockoutPlugin.smali" \
    '.method protected updateServiceEnabledState(Landroid/content/Context;)V' \
    "$tmp_dir/lockout_noop.smali"

printf '=== 4. SETTING DEFAULT LANDING SCREEN & TRIMMING DRAWER ===\n'
cat >"$tmp_dir/home_screen.smali" <<'EOF'
.method public static getHomeScreen()Lcom/google/android/music/ui/HomeActivity$Screen;
    .locals 1

    sget-object v0, Lcom/google/android/music/ui/HomeActivity$Screen;->MY_LIBRARY:Lcom/google/android/music/ui/HomeActivity$Screen;

    return-object v0
.end method
EOF
replace_smali_method \
    "$work_dir/smali_classes2/com/google/android/music/ui/HomeActivity\$Screen.smali" \
    '.method public static getHomeScreen()Lcom/google/android/music/ui/HomeActivity$Screen;' \
    "$tmp_dir/home_screen.smali"

cat >"$tmp_dir/menu_screens.smali" <<'EOF'
.method public static getMenuScreens(Landroid/content/Context;)Ljava/util/List;
    .locals 2
    .annotation system Ldalvik/annotation/Signature;
        value = {
            "(",
            "Landroid/content/Context;",
            ")",
            "Ljava/util/List<",
            "Lcom/google/android/music/ui/HomeActivity$Screen;",
            ">;"
        }
    .end annotation

    new-instance v0, Ljava/util/ArrayList;

    invoke-direct {v0}, Ljava/util/ArrayList;-><init>()V

    sget-object v1, Lcom/google/android/music/ui/HomeActivity$Screen;->MY_LIBRARY:Lcom/google/android/music/ui/HomeActivity$Screen;

    invoke-virtual {v0, v1}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    sget-object v1, Lcom/google/android/music/ui/HomeActivity$Screen;->RECENTS:Lcom/google/android/music/ui/HomeActivity$Screen;

    invoke-virtual {v0, v1}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    sget-object v1, Lcom/google/android/music/ui/HomeActivity$Screen;->SETTINGS:Lcom/google/android/music/ui/HomeActivity$Screen;

    invoke-virtual {v0, v1}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    return-object v0
.end method
EOF
replace_smali_method \
    "$work_dir/smali_classes2/com/google/android/music/ui/HomeMenuScreens.smali" \
    '.method public static getMenuScreens(Landroid/content/Context;)Ljava/util/List;' \
    "$tmp_dir/menu_screens.smali"

replace_in_file \
    "$work_dir/res/layout/play_drawer_container.xml" \
    '<ListView android:id="@id/play_drawer_list" style="@style/PlayDrawerList" />' \
    '<ListView android:id="@id/play_drawer_list" android:paddingTop="56.0dp" android:clipToPadding="false" style="@style/PlayDrawerList" />' \
    1

printf '=== 5. DE-CLUTTERING MUSIC SETTINGS ===\n'
if [[ "$ENABLE_EXTRA_SETTINGS" == "1" ]]; then
    cat >"$tmp_dir/settings_sideload.smali" <<'EOF'
.method private showPreferencesForSideloadedUsers()V
    .locals 2

    invoke-virtual {p0}, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->getPreferenceScreen()Landroid/preference/PreferenceScreen;

    move-result-object v0

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mAccountCategory:Landroid/preference/PreferenceCategory;

    if-eqz v1, :cond_0

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceScreen;->removePreference(Landroid/preference/Preference;)Z

    :cond_0
    sget v1, Lcom/google/android/music/R$string;->settings_category_privacy_location_key:I

    invoke-virtual {p0, v1}, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->getString(I)Ljava/lang/String;

    move-result-object v1

    invoke-virtual {p0, v1}, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->findPreference(Ljava/lang/CharSequence;)Landroid/preference/Preference;

    move-result-object v1

    if-eqz v1, :cond_1

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceScreen;->removePreference(Landroid/preference/Preference;)Z

    :cond_1
    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mDeveloperCategory:Landroid/preference/PreferenceCategory;

    if-eqz v1, :cond_dev

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceScreen;->removePreference(Landroid/preference/Preference;)Z

    :cond_dev
    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mDownloadingCategory:Landroid/preference/PreferenceCategory;

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceScreen;->removePreference(Landroid/preference/Preference;)Z

    iget-object v0, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mGeneralCategory:Landroid/preference/PreferenceCategory;

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mUserQuizScreen:Landroid/preference/PreferenceScreen;

    if-eqz v1, :cond_2

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceCategory;->removePreference(Landroid/preference/Preference;)Z

    :cond_2
    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mManageDeviceScreen:Landroid/preference/PreferenceScreen;

    if-eqz v1, :cond_3

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceCategory;->removePreference(Landroid/preference/Preference;)Z

    :cond_3
    iget-object v0, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mAccountCategory:Landroid/preference/PreferenceCategory;

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mRefreshScreen:Landroid/preference/PreferenceScreen;

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceCategory;->removePreference(Landroid/preference/Preference;)Z

    iget-object v0, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamingCategory:Landroid/preference/PreferenceCategory;

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamOnlyOnWifi:Landroid/preference/SwitchPreference;

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceCategory;->removePreference(Landroid/preference/Preference;)Z

    iget-object v0, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamingCategory:Landroid/preference/PreferenceCategory;

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamQualityForMobile:Landroid/preference/PreferenceScreen;

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceCategory;->removePreference(Landroid/preference/Preference;)Z

    iget-object v0, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamingCategory:Landroid/preference/PreferenceCategory;

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamQualityForWifi:Landroid/preference/PreferenceScreen;

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceCategory;->removePreference(Landroid/preference/Preference;)Z

    iget-object v0, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamingCategory:Landroid/preference/PreferenceCategory;

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mCachedStreamed:Landroid/preference/SwitchPreference;

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceCategory;->removePreference(Landroid/preference/Preference;)Z

    iget-object v0, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamingCategory:Landroid/preference/PreferenceCategory;

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mContentFilter:Landroid/preference/SwitchPreference;

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceCategory;->removePreference(Landroid/preference/Preference;)Z

    iget-object v0, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamingCategory:Landroid/preference/PreferenceCategory;

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mParentalControlScreen:Landroid/preference/PreferenceScreen;

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceCategory;->removePreference(Landroid/preference/Preference;)Z

    return-void
.end method
EOF
else
    cat >"$tmp_dir/settings_sideload.smali" <<'EOF'
.method private showPreferencesForSideloadedUsers()V
    .locals 2

    invoke-virtual {p0}, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->getPreferenceScreen()Landroid/preference/PreferenceScreen;

    move-result-object v0

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mAccountCategory:Landroid/preference/PreferenceCategory;

    if-eqz v1, :cond_0

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceScreen;->removePreference(Landroid/preference/Preference;)Z

    :cond_0
    sget v1, Lcom/google/android/music/R$string;->settings_category_privacy_location_key:I

    invoke-virtual {p0, v1}, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->getString(I)Ljava/lang/String;

    move-result-object v1

    invoke-virtual {p0, v1}, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->findPreference(Ljava/lang/CharSequence;)Landroid/preference/Preference;

    move-result-object v1

    if-eqz v1, :cond_1

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceScreen;->removePreference(Landroid/preference/Preference;)Z

    :cond_1
    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mDeveloperCategory:Landroid/preference/PreferenceCategory;

    if-eqz v1, :cond_dev

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceScreen;->removePreference(Landroid/preference/Preference;)Z

    :cond_dev
    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mGeneralCategory:Landroid/preference/PreferenceCategory;

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceScreen;->removePreference(Landroid/preference/Preference;)Z

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mDownloadingCategory:Landroid/preference/PreferenceCategory;

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceScreen;->removePreference(Landroid/preference/Preference;)Z

    iget-object v0, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mAccountCategory:Landroid/preference/PreferenceCategory;

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mRefreshScreen:Landroid/preference/PreferenceScreen;

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceCategory;->removePreference(Landroid/preference/Preference;)Z

    iget-object v0, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamingCategory:Landroid/preference/PreferenceCategory;

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamOnlyOnWifi:Landroid/preference/SwitchPreference;

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceCategory;->removePreference(Landroid/preference/Preference;)Z

    iget-object v0, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamingCategory:Landroid/preference/PreferenceCategory;

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamQualityForMobile:Landroid/preference/PreferenceScreen;

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceCategory;->removePreference(Landroid/preference/Preference;)Z

    iget-object v0, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamingCategory:Landroid/preference/PreferenceCategory;

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamQualityForWifi:Landroid/preference/PreferenceScreen;

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceCategory;->removePreference(Landroid/preference/Preference;)Z

    iget-object v0, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamingCategory:Landroid/preference/PreferenceCategory;

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mCachedStreamed:Landroid/preference/SwitchPreference;

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceCategory;->removePreference(Landroid/preference/Preference;)Z

    iget-object v0, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamingCategory:Landroid/preference/PreferenceCategory;

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mContentFilter:Landroid/preference/SwitchPreference;

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceCategory;->removePreference(Landroid/preference/Preference;)Z

    iget-object v0, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mStreamingCategory:Landroid/preference/PreferenceCategory;

    iget-object v1, p0, Lcom/google/android/music/ui/settings/MusicSettingsActivity;->mParentalControlScreen:Landroid/preference/PreferenceScreen;

    invoke-virtual {v0, v1}, Landroid/preference/PreferenceCategory;->removePreference(Landroid/preference/Preference;)Z

    return-void
.end method
EOF
fi
replace_smali_method \
    "$work_dir/smali_classes2/com/google/android/music/ui/settings/MusicSettingsActivity.smali" \
    '.method private showPreferencesForSideloadedUsers()V' \
    "$tmp_dir/settings_sideload.smali"

printf '=== 6. PRE-BUILD AUTHORITY SANITY CHECK ===\n'
if grep -n "android:authorities=\"${OLD_PKG}" "$manifest"; then
    printf 'Error: leftover %s provider authority found in AndroidManifest.xml\n' "$OLD_PKG" >&2
    exit 1
fi
printf 'All provider authorities renamed to %s.*\n' "$NEW_PKG"

printf '=== 7. BUILDING, ALIGNING & SIGNING APK ===\n'
rm -f "$out_unsigned" "$out_aligned" "$out_signed"

win_work=$(cygpath -w "$work_dir")
win_unsigned=$(cygpath -w "$out_unsigned")
win_aligned=$(cygpath -w "$out_aligned")
win_signed=$(cygpath -w "$out_signed")

apktool.bat b "$win_work" -o "$win_unsigned"
zipalign -f -p 4 "$out_unsigned" "$out_aligned"

if [[ ! -f "$keystore" ]]; then
    printf 'Error: keystore not found at %s\n' "$keystore" >&2
    exit 1
fi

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

printf '=== 8. VERIFYING OUTPUT APK ===\n'
apksigner.bat verify --print-certs "$win_signed"
aapt2 dump badging "$out_signed" | grep -E '^(package:|targetSdkVersion:|application-label:)' || true

printf '\nDone: %s\n' "$out_signed"
printf 'Install side-by-side with:\n  adb install "%s"\n' "$out_signed"
