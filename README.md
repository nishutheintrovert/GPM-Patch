# Google Play Music (8.26.8771-1.T) — Offline Local-Only Patch Audit

Repeatable reverse engineering audit and patching toolkit for turning **Google Play Music `8.26.8771-1.T`** (`versionCode 87711`, `targetSdkVersion 28`, `noarch`) into a self-contained local-only music player under a custom package ID (`com.nishutheintrovert.playmusic`, launcher label **Play Music**) so the Play Store stops overwriting it.

---

## Required Tools

Verify everything is on `$PATH` before starting:

```bash
./0a-env_check.sh
```

| Package / Source               | Required Commands                        | Role                                                                     |
| :----------------------------- | :--------------------------------------- | :----------------------------------------------------------------------- |
| **JDK (Oracle or Adoptium)**   | `java`, `keytool`                        | Runs Apktool and `apksigner.bat`; generates `playmusic.jks`              |
| **Android SDK Build-Tools**    | `aapt2`, `zipalign`, `apksigner.bat`     | Reads APK badging, aligns APK, signs and verifies V2/V3 certificates     |
| **Android SDK Platform-Tools** | `adb`                                    | Device page-size/ABI check, side-by-side install, app launch, and logcat |
| **Apktool (Windows)**          | `apktool.bat`                            | Decodes (`d`) and rebuilds (`b`) resources and smali                     |
| **Git Bash / MSYS2 Built-ins** | `awk`, `grep`, `sed`, `unzip`, `cygpath` | Smali/XML patching, archive inspection, POSIX-to-Windows path conversion |

---

## Script Map

| File                       | Purpose                                                                                                                              | Output                                                      |
| :------------------------- | :----------------------------------------------------------------------------------------------------------------------------------- | :---------------------------------------------------------- |
| `0a-env_check.sh`          | Verifies all required tools on `$PATH` and prints versions                                                                           | stdout                                                      |
| `0b-check_device.sh`       | Checks connected phone model, Android SDK, CPU ABIs, 4 KB/16 KB page size, and stock GPM path                                        | stdout                                                      |
| `0c-check_apk.sh`          | Inspects candidate `.apk` files in-place (`classes*.dex`, `.so` ABIs/`noarch`, `targetSdkVersion`)                                   | stdout                                                      |
| `1-audit_and_roundtrip.sh` | Audits manifest, providers, server-error strings, Settings XML, and smali URIs (`--build` runs an unmodified round-trip build test)  | `dumps/1-audit_report.txt` (+ `stage1_out/` with `--build`) |
| `2-inspect_targets.sh`     | Maps exact rename targets, tutorial activities, `music_settings.xml`, and navigation drawer classes                                  | `dumps/2-targets.txt`                                       |
| `3-dump_smali_core.sh`     | Dumps `HomeActivity`, `TutorialLaunchActivity`, `LockoutPlugin`, `MusicSettingsActivity`, and `HomeMenuScreens`                      | `dumps/3-smali_core.txt`                                    |
| `4-dump_smali_hooks.sh`    | Dumps `TutorialUtils`, `HomeActivity$Screen`, `Feature` flags, `showPreferencesForSideloadedUsers`, and manifest `<provider>` blocks | `dumps/4-smali_hooks.txt`                                   |
| `5-dump_gms_and_fcm.sh`    | Dumps `BaseGmsClient.getRemoteService`, `GoogleApiClientConnecting`, Awareness classes, and `FcmPlugin` / `FcmRegistrationWorker`    | `dumps/5-gms_and_fcm.txt`                                   |
| `6-dump_drawer_ui.sh`      | Dumps `PlayDrawerLayout` layouts, dimens, inset hooks, and adapter header logic                                                      | `dumps/6-drawer_ui.txt`                                     |
| `7-patch_and_build.sh`     | Copies the clean decoded folder to `./work_patched`, applies all patches, builds, aligns, signs, and verifies the final APK          | `dist/playmusic-local-signed.apk`                           |
| `8-capture_logcat.sh`      | Clears logcat, launches the patched app, waits `[N]` seconds (default `10`), and saves crash/app logs                                | `dumps/8-crash_log.txt`                                     |

---

## One-Time Setup

### 1. Generate Your Signing Keystore

Run once and back up `playmusic.jks` outside Git (`.gitignore` blocks `*.jks`). Always reuse the exact same keystore so future rebuilds install cleanly over existing installs without wiping playlists or settings.

```bash
keytool -genkeypair -v     -keystore playmusic.jks     -alias playmusic     -keyalg RSA     -keysize 2048     -validity 10000
```

### 2. Optional: Check Target Device & Candidate APK

```bash
./0b-check_device.sh
./0c-check_apk.sh ./google-play-music-8-26-8771-1-t.apk
```

Confirm the APK reports `DEX: classes.dex,classes2.dex`, `ABIs: noarch`, and `targetSdkVersion:'28'`.

### 3. Decode the Base APK

Keep the decoded directory untouched—`7-patch_and_build.sh` always copies it into `./work_patched` before editing.

```bash
apktool.bat d ./google-play-music-8-26-8771-1-t.apk -o ./google-play-music-8-26-8771-1-t
```

---

## Fast Rebuild Path

If you already have `./google-play-music-8-26-8771-1-t` and `./playmusic.jks`, jump straight to building:

```bash
./7-patch_and_build.sh ./google-play-music-8-26-8771-1-t ./playmusic.jks
```

To omit **Sleep timer** and **Export local playlists** from Settings, disable the extra-settings toggle:

```bash
ENABLE_EXTRA_SETTINGS=0 ./7-patch_and_build.sh ./google-play-music-8-26-8771-1-t ./playmusic.jks
```

### What `7-patch_and_build.sh` Patches

1. **Package & Authority Rename:** Renames `com.google.android.music` to `com.nishutheintrovert.playmusic` across `AndroidManifest.xml` (package, `taskAffinity`, deep-link host, and all 7 `<provider android:authorities>`), `res/xml/*` (`searchable.xml`, `syncadapter.xml`, `wearable_app_desc.xml`, `shortcuts.xml`), and exact smali authority/resource/whitelist literals. Keeps launcher name as **Play Music** and disables the cloud `START_IFL` shortcut.
2. **Server Error & Kill-Switch Bypass:** Short-circuits `TutorialUtils.launchTutorialOnStartupIfNeeded()` (marks tutorial viewed and returns `false`), disables `Feature.isLockoutEnabled()` and `Feature.isTransferInMenuEnabled()`, and no-ops `LockoutPlugin.updateServiceEnabledState()` to stop startup `PACKAGE_CHANGED` broadcast churn.
3. **GMS Signature Crash & Background Wakeup Fixes:** Redirects `BaseGmsClient.getRemoteService()`'s `:catch_2` (`SecurityException`) to its built-in graceful failure path (`:goto_2`) so first-party GMS signature rejections never crash the `:main` process, and no-ops `FcmPlugin.onApplicationCreated()` to stop WorkManager `FcmRegistrationWorker` wakeups.
4. **Landing Screen & Navigation Drawer:** Forces `HomeActivity$Screen.getHomeScreen()` to `MY_LIBRARY`, trims `HomeMenuScreens.getMenuScreens()` to **Music library**, **Recents**, and **Settings**, and adds `android:paddingTop="56.0dp"` + `android:clipToPadding="false"` to `res/layout/play_drawer_container.xml` so **Music library** clears modern status-bar/camera cutouts.
5. **Music Settings Cleanup:** Removes **Account**, **Privacy & Location** (`Delete my library`, history, location), **About Play Music** (`mDeveloperCategory` / `Privacy Policy`), and streaming/download clutter inside `showPreferencesForSideloadedUsers()` while keeping **Playback** (Equaliser, external devices autoplay, lock screen album art) and, when `ENABLE_EXTRA_SETTINGS=1`, **General** (**Export local playlists** and **Sleep timer**).

---

## Full Audit & Re-Inspection Workflow

Run Steps `1` through `6` whenever you want to audit the decoded APK or generate fresh `./dumps/*.txt` files to inspect:

```bash
# Step 1: Audit manifest, strings, authorities, and settings (add --build for unmodified round-trip test)
./1-audit_and_roundtrip.sh ./google-play-music-8-26-8771-1-t
# Optional round-trip toolchain verification:
./1-audit_and_roundtrip.sh --build ./google-play-music-8-26-8771-1-t ./playmusic.jks

# Steps 2-6: Generate targeted smali and XML dumps in ./dumps/
./2-inspect_targets.sh ./google-play-music-8-26-8771-1-t
./3-dump_smali_core.sh ./google-play-music-8-26-8771-1-t
./4-dump_smali_hooks.sh ./google-play-music-8-26-8771-1-t
./5-dump_gms_and_fcm.sh ./google-play-music-8-26-8771-1-t
./6-dump_drawer_ui.sh ./google-play-music-8-26-8771-1-t
```

> **Note:** Scripts `3` and `4` contain line-number offsets tailored to `8.26.8771-1.T` to preserve the exact audit trail.

---

## Installing & Post-Install Steps

```bash
# First-time side-by-side install (keeps stock GPM untouched)
adb install "./dist/playmusic-local-signed.apk"

# In-place update after tweaking 7-patch_and_build.sh (preserves permissions & playlists)
adb install -r "./dist/playmusic-local-signed.apk"

# Clean reinstall (clears stale WorkManager jobs or cached app data)
adb uninstall com.nishutheintrovert.playmusic
adb install "./dist/playmusic-local-signed.apk"
```

### Post-Install Checklist on Phone

1. Open **Play Music** and grant the storage / audio permission prompt so local tracks index.
2. On Android 13+, open **Settings → Apps → Google Play Music** (verify `com.nishutheintrovert.playmusic` at the bottom of App Info) → **Notifications** → toggle **Allow** once so media playback controls appear in the shade and on the lock screen.

---

## Debugging & Capturing Logcat

If the app crashes or behaves unexpectedly after a tweak or OS update:

```bash
# Automated capture (clears logcat, launches app, waits 10s, writes ./dumps/8-crash_log.txt)
./8-capture_logcat.sh 10

# Quick fatal-only check
adb logcat -d -s AndroidRuntime:E
```

---
