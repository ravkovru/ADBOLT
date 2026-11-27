# ADBOLT

Native SwiftUI macOS utility for local Android device management over ADB.

## Features

- A compact Overview page shows ADB health and the selected device. The separate Devices page is the ADB Monitor and owns the full USB/Wi‑Fi list and connection controls.
- ADB Monitor refreshes every 10 seconds, shows `device`, `unauthorized`, `offline`, and other reported states, and checks local ADB mDNS pairing/connection services. Wi‑Fi endpoints are shown only when ADB reports a network serial.
- The local network discovery card lists ADB devices/services announced through mDNS (including Android TV and legacy `_adb._tcp` where advertised), shows the exact endpoint and whether it is a connection or pairing port, and connects directly to an available endpoint. Pairing-only entries open the pairing flow.
- When a newly connected device is selected, ADBOLT reads Android properties, advertised system features, display size, memory snapshot, storage, and CleanYourTV package state. TV classification uses Android TV feature/property signals and shows the evidence; a weak match is labelled as possible.
- Android TV devices with detected or possible TV signals get a CleanYourTV card. If a TV is not identified, the user can show the bundled APK card manually. CleanYourTV installation does not require a model/codename compatibility lookup: ADBOLT checks the bundled APK SHA-256 and known minimum Android API, then Android enforces package/signature compatibility. The card shows the project icon, source commit, author, version, minimum Android level and signing details. Install or reinstall directly from ADBOLT after a device-specific confirmation; the app is never removed first and ADBOLT verifies the installed version afterwards.
- ADBOLT bundles its branded design pack (app icon, logo, palette metadata) and the CleanYourTV application icon. CleanYourTV's MIT notice and bundled font/icon license notices ship inside the app resources. The interface keeps the existing dark graphite/navy base with turquoise and cyan accents.
- The connection wizard walks through USB authorization or Wi‑Fi pairing and connection. It keeps the temporary pairing endpoint separate from the later connection endpoint and links to the existing QR and manual entry flows.
- Read-only connection diagnostics report the installed Platform Tools version, ADB server/device list, host features, mDNS services, and (for the explicitly selected online device) its ADB state and model. Results and errors appear in the app.
- Wireless pairing and connection with separate pairing and connection endpoints. ADBOLT can generate the documented `WIFI:T:ADB` QR locally, wait for its matching mDNS pairing service, and run `adb pair`; the traditional six-digit workflow stays available.
- Push files to `Download`, pull a selected path under `/sdcard/`, and install a user-selected APK directly to the explicitly selected online device. ADBOLT shows the file size and SHA-256 and asks for confirmation. APK replacement/update (`adb install -r`) is an optional separate choice; ADB/Android still validates package signature, version, and device compatibility.
- Confirmed shell commands, device information, recent log output, and connection checks.
- After selecting a connected device, the Devices monitor provides a single **Power and modes** menu for ordinary reboot, recovery, bootloader/fastboot, ADB sideload, and shutdown. Each action is individually confirmed and names the target serial. ADB only submits the request; support varies by device and a successful ADB response does not prove that a vendor-specific mode was entered.
- Fastboot bootloader unlock/lock for an explicitly detected device, with a serial-specific typed confirmation and on-device confirmation.
- Read-only Fastboot partition backup for selected boot/recovery images when the device implements `fastboot fetch`; failed or unsupported partitions are listed instead of reported as saved. This is not a full device backup.
- ADB cache workflow lists installed apps from the selected Android profile. It opens the selected app's Android settings page for the normal cache-clearing flow; direct cache-only removal is offered only when `run-as` access is available.
- Maintenance can open Android's own storage settings and read the three UI animation scales. The optional 0.5× setting shortens visual transitions only; the original values can be restored. It does not increase CPU speed or guarantee faster app operation. Android restricts access to many app cache/temp folders, so direct cleanup is limited to the selected app cache where `run-as` allows it; no broad temporary-file deletion is offered.
- App and cache rows use the same expanded exact-ID catalog for Android/AOSP, Samsung, Google, and common apps. Unknown IDs keep the honest “Название не определено” label and show that no verified catalog entry exists; labels are never guessed from package-name fragments. Basic `pm list packages` returns package IDs, not localized app labels, so coverage depends on the local catalog. Native SF Symbols are category icons rather than the app's actual launcher icon.
- Diagnostic cards run against the selected device and show their result in the app without a confirmation dialog or a command transcript.
- Custom firmware compatibility section. The app checks current official LineageOS and CalyxOS catalogs online, matches codename and (where the catalog publishes it) exact model number, and shows the source and check time. A missing or unreachable record is reported as unconfirmed.
- Profile-scoped package hide/restore, package list export, and protection for key Android components.

## Safety and limitations

- Shell parameters are passed to `Process` as arguments, not assembled into a host shell command. Commands run asynchronously and display stdout/stderr and exit status.
- A reboot mode action only switches modes. Flashing, factory reset, and image downloads are not performed.
- Shutdown and reboot commands are device/vendor-dependent. ADBOLT reports that the command was accepted by ADB, not that a disconnected device physically powered down or entered a particular mode.
- APK installation is explicitly user initiated and device-specific. ADBOLT does not silently downgrade, bypass signature checks, remove the existing app first, or install to multiple devices. Replacement is opt-in and preserves app data only when Android accepts the update as compatible.
- Bootloader unlock and relock are destructive: Android's documented state transitions wipe user data. Unlocking weakens boot verification; relocking an unsupported or incorrectly signed OS may leave the device unable to boot. Both commands require an exact serial confirmation in ADBOLT and a second confirmation on the phone. Back up first and follow the device/OS developer's exact relocking instructions. ADBOLT does not verify that an installed custom OS is safe to relock.
- ADBOLT can attempt read-only backups of selected partitions with `fastboot fetch`. Support varies by bootloader/fastbootd and OEM; Android documents fetch primarily for `vendor_boot`, and fastbootd limits it to unlocked debuggable builds. A locked bootloader commonly refuses partition reads. Verify image files and sizes before relying on a backup. Userdata is encrypted and not included; unlocking erases it. Copy photos/documents separately with the file transfer screen and use Android's own backup/transfer for app data.
- Direct cache-only removal through ADB is restricted to apps that allow `run-as` (typically debug builds). For ordinary apps, ADBOLT opens Android's app settings so the user can clear cache using the OS control; it never runs `pm clear`, which would remove application data too.
- QR pairing uses a local random service name and temporary secret. The secret is not written to the activity log and is cleared after success, failure, timeout, or cancellation. QR pairing requires Android's ADB QR scanner and mDNS visibility on the same trusted Wi‑Fi network.
- Package `uninstall --user` hides/removes a package only for the selected Android user/profile. It does not remove the APK from the system image and may not free storage. Restore uses `cmd package install-existing --user`.
- Critical Android package IDs are blocked. Package changes require confirmation that identifies the device, package, profile, command, and recovery command.
- There is no RAM cleaner. Android manages memory; force-closing processes can reduce performance and battery life.
- There is no guaranteed-speed optimizer. The animation setting changes only Android UI transition durations, and the storage page leaves cleanup choices to Android and the user.
- The compatibility check needs internet access to read official project catalogs. It does not infer support from a marketing name or similar model. Catalog entries confirm only device listing; verify current firmware, bootloader, variant, and all project requirements in the linked official device guide. A positive catalog result does not mean a device is ready to flash.
- Package state is read per selected Android profile and can be exported. Key framework/UI/telephony/permission components are blocked. The package list uses read-only package manager queries; applying hide/restore is always individually confirmed.

## Requirements

- macOS 13 or newer.
- Android SDK Platform Tools (`adb`). Default path: `/opt/homebrew/bin/adb`.
- USB debugging authorization, or Android wireless debugging enabled on a trusted shared Wi‑Fi network.
- Wi‑Fi QR pairing requires a compatible Android wireless-debugging screen and local mDNS visibility. Manual IP, port, and pairing-code entry remains available.
- Network discovery only finds ADB services announced and visible on the current local network. Devices with wireless debugging disabled, blocked mDNS/multicast, guest-network isolation, or non-advertised legacy TCP ADB will not appear; use the manual IP:port connection for those devices. ADBOLT does not scan unrelated network ranges.
- CleanYourTV is built from the official source tag `v3.6.0` (commit `f63a1ebcdcd63aae1ec1b6f62aa4d2a6858c116b`); upstream does not publish APK binaries. The bundled APK uses a local Android Debug signing key, not a CleanYourTV publisher key. Android may reject it as an update if another signing key is already installed; ADBOLT never removes the current app first. In that case use the official project instructions and decide separately how to proceed.
- Installing the bundled CleanYourTV APK does not require Android SDK Build Tools or an APK file picker. Android 8.0 / API 26 or newer is required. The separate ADBOLT source-build step below needs JDK 17, Android SDK Platform 34 and Build Tools with `apksigner`; end users need only ADB Platform Tools to connect devices.
- ADB cannot confirm OTA or application updates the device/vendor has not advertised. The TV card opens the manufacturer's update screen; the user reviews and applies any offered update there. ADBOLT does not install OS or component updates automatically.

## Windows support

ADBOLT currently supports macOS only. The SwiftUI application cannot include or install Windows drivers. A Windows edition requires a separate client and installer using official Android SDK Platform Tools. Driver guidance should point to the official Google USB driver for Google devices and the appropriate OEM driver for other manufacturers. Any future installer must show the publisher and source, ask the user before running a driver installer, and leave Windows driver signature enforcement enabled. ADBOLT does not download drivers or claim Windows support.

Official references:

- Platform Tools for Windows: <https://developer.android.com/tools/releases/platform-tools>
- Google USB Driver: <https://developer.android.com/studio/run/win-usb>
- Manufacturer USB drivers: <https://developer.android.com/studio/run/oem-usb>

## Build and run

```sh
./scripts/create-macos-installer.sh
```

The script creates `outputs/ADBOLT-Installer-macOS-arm64.dmg`. Open it and drag `ADBOLT.app` onto the Applications shortcut. This is a drag-and-drop installer image; it does not run a privileged installer or change system settings. The app is ad-hoc signed and not notarized, so macOS may ask you to confirm its first launch in Privacy & Security.

To rebuild the embedded CleanYourTV APK from its pinned official source, install JDK 17 and Android SDK Platform 34, then run `./scripts/build-cleanyourtv.sh`. The script checks the exact Git commit, runs the upstream release unit tests and lint, builds the APK, verifies its signing certificate and updates the manifest. This is only needed when updating the bundled CleanYourTV version; the repository already contains the APK resource, so normal ADBOLT packaging needs no Android SDK.

The packaged `.app` and ZIP are ad-hoc signed development builds, not signed with a Developer ID and not notarized. Distribution outside the development machine requires Developer ID signing and notarization.

## Sources

- Android Debug Bridge: <https://developer.android.com/tools/adb>
- Android Package Manager shell `list packages` options and output: <https://android.googlesource.com/platform/frameworks/base/+/main/services/core/java/com/android/server/pm/PackageManagerShellCommand.java>
- Android bootloader states and unlock/lock behavior: <https://source.android.com/docs/security/features/verifiedboot/device-state>
- Fastbootd and partition fetch support/limits: <https://source.android.com/docs/core/architecture/bootloader/fastbootd>
- Android device pairing and QR workflow: <https://developer.android.com/studio/run/device>
- CleanYourTV official v3.6.0 source: <https://github.com/Gathin23/cleanyourtv/tree/v3.6.0>
- CleanYourTV package ID and Android requirements in the official v3.6.0 build file: <https://github.com/Gathin23/cleanyourtv/blob/v3.6.0/launcher/app/build.gradle>
- ADB Wi‑Fi QR protocol and pairing service: <https://android.googlesource.com/platform/packages/modules/adb/+/HEAD/docs/dev/adb_wifi.md>
- Platform Tools releases: <https://developer.android.com/tools/releases/platform-tools>
- Windows USB driver requirements and OEM sources: <https://developer.android.com/studio/run/win-usb>, <https://developer.android.com/studio/run/oem-usb>
- LineageOS device catalog: <https://wiki.lineageos.org/devices/>
- CalyxOS supported devices and installer: <https://calyxos.org/install/>
