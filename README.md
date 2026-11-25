# ADBOLT

Native macOS utility for Android device discovery, USB and Wi-Fi ADB pairing, file transfer, command execution, and cautious device maintenance.

## Features

- Native SwiftUI interface with USB / Wi-Fi connection status.
- Device discovery using `adb devices -l`.
- Wireless debugging pairing (`adb pair`) and connect (`adb connect`). Pair port and connection port are intentionally separate.
- File push to `/sdcard/Download/` and pull from a specific user-selected path.
- Device information, log capture, restart and confirmed custom shell commands.
- ADB connectivity checks and server restart.
- GrapheneOS compatibility notes and links to official installation instructions.

## Safety choices

- Shell commands are passed as argument arrays; no shell interpolation is used by the macOS process launcher.
- Every shell command is shown in a confirmation dialog before it runs.
- Cache clearing is explicitly package-scoped and warns that Android `pm clear` also removes app data.
- There is no RAM cleaner. Android manages memory itself; forcing processes closed is counterproductive.
- System-app removal/debloat scripts and third-party tweak packs are not included. ADB uninstall of a system app generally hides it for a profile without removing the system image and can produce unsupported states, including on GrapheneOS.
- GrapheneOS flashing is not performed by this utility. Use the official GrapheneOS installer for a supported Pixel and back up data first.

## Requirements

- macOS 13+
- Android Platform Tools (`adb`), default path `/opt/homebrew/bin/adb`.
- USB debugging enabled and authorized, or Android 11+ Wireless debugging pairing on the same trusted network.

## Build and run

```sh
swift build -c release
.build/release/ADBOLT
```

A prebuilt unsigned local `.app` is included in the release archive. On another Mac, Gatekeeper may prompt because this development build is not notarized; production distribution should use Developer ID signing and notarization.

## Current limitations

- Pulling files requires typing a path under `/sdcard/` (scoped storage may block some locations).
- Wireless pairing expects the pairing IP:port and pairing code from the Android Wireless debugging screen.
- This is an early 0.1.0 build; it is not a replacement for OEM recovery or official OS installers.

## Sources

- Android ADB / Wireless debugging: <https://developer.android.com/tools/adb>
- GrapheneOS FAQ: <https://grapheneos.org/faq>
- GrapheneOS install guide: <https://grapheneos.org/install/>
- GrapheneOS discussion of removing system apps: <https://discuss.grapheneos.org/d/11527-remove-native-android-apps/11>
