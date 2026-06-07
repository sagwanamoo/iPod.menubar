# iPod Menu Bar

**A nostalgic iPod-style music controller that lives in your macOS menu bar.**

> [!NOTE]
>
> - This project is a macOS menu bar app.
> - Music controls require permission to automate the macOS Music app.
> - Photo and media counts require the matching macOS privacy permissions.
> - This repository does not include signing certificates, provisioning profiles, or private keys.

![Platform](https://img.shields.io/badge/platform-macOS-lightgrey)
![Swift](https://img.shields.io/badge/Swift-5.9-orange)
![SwiftPM](https://img.shields.io/badge/build-SwiftPM-blue)
![AppKit](https://img.shields.io/badge/UI-AppKit-black)
![WebKit](https://img.shields.io/badge/view-WebKit-0A84FF)

`Swift` `AppKit` `WebKit` `CoreAudio` `Photos` `Music` `Menu Bar`

## Overview

<img width="254" height="437" alt="Image" src="https://github.com/user-attachments/assets/06d7124b-d57d-4de6-a1cc-2fcba96c0b0f" />

iPod Menu Bar adds a small `iPod` item to the macOS menu bar. Click it to open a compact iPod-inspired interface with a classic screen, click wheel, Apple Music integration, Mac storage information, battery status, audio output detection, and lightweight native feedback.

The app is built as an editable Swift Package and packaged into a macOS `.app` bundle with a small shell script.

## Features

- Menu bar resident `iPod` launcher
- iPod-style WebKit interface
- Click wheel interaction with trackpad haptic feedback
- Apple Music now-playing state
- Music play, pause, previous, next, volume, and scrub controls
- Music library listing through macOS automation permission
- Mac storage summary
- Photos and videos count with Photos permission
- Battery level and charger detection
- Earphones, AirPods, Bluetooth, and audio output detection

## Requirements

- macOS 13 or later
- Xcode command line tools
- Swift Package Manager
- Music app access permission for music control
- Photos permission for photo and video counts

## Build

```bash
./scripts/build_app.sh
```

The packaged app is created at:

```text
build/iPodMenuBarApp.app
```

Open it with:

```bash
open build/iPodMenuBarApp.app
```

## Native State Check

Use this command to inspect the native data sent to the iPod interface without opening the UI:

```bash
build/iPodMenuBarApp.app/Contents/MacOS/iPodMenuBarApp --print-native-state
```

This prints storage, hardware, Music, and Photos state as JSON.

## Permissions

The app may ask for macOS permissions depending on what you use:

- **Music Automation**: required to read now-playing state and send playback commands.
- **Photos**: required to count photos and videos.
- **Audio and Battery APIs**: used to show earphones, output device, battery, and charger state.

If Music control does not work, open:

```text
System Settings > Privacy & Security > Automation
```

Then allow `iPodMenuBarApp` to control Music.

## Project Structure

```text
.
├── Package.swift
├── Packaging
│   ├── Info.plist
│   └── PkgInfo
├── Sources
│   └── iPodMenuBarApp
│       ├── main.swift
│       └── Resources
│           └── index.html
└── scripts
    └── build_app.sh
```

## Distribution

For personal testing, build the app and zip the generated `.app` bundle:

```bash
ditto -c -k --sequesterRsrc --keepParent build/iPodMenuBarApp.app iPodMenuBarApp.zip
```

For public distribution, sign and notarize the app with an Apple Developer ID before attaching it to a GitHub Release.

## Privacy

This repository is source-only. It intentionally excludes:

- `.build/`
- `build/`
- `*.app/`
- signing certificates
- provisioning profiles
- private keys
- API tokens

The bundle identifier is set to:

```text
com.ipodmenubar.app
```
