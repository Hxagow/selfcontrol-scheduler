# SelfControl Scheduler

[![Build](https://github.com/Hxagow/selfcontrol-scheduler/actions/workflows/build.yml/badge.svg)](https://github.com/Hxagow/selfcontrol-scheduler/actions/workflows/build.yml)
[![Latest release](https://img.shields.io/github/v/release/Hxagow/selfcontrol-scheduler)](https://github.com/Hxagow/selfcontrol-scheduler/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

A small macOS menu bar companion for [SelfControl](https://github.com/SelfControlApp/selfcontrol). It starts SelfControl automatically during the weekly time windows you configure.

SelfControl Scheduler does not bypass macOS security. When a new block starts, macOS may ask you to approve SelfControl with an administrator password.

## Download

**[Download the latest app](https://github.com/Hxagow/selfcontrol-scheduler/releases/latest/download/SelfControl-Scheduler.zip)**

> [!IMPORTANT]
> SelfControl Scheduler requires the official [SelfControl app](https://selfcontrolapp.com/) to be installed at `/Applications/SelfControl.app`.
>
> The current release is ad-hoc signed and is **not notarized by Apple**. macOS may block it on first launch. After moving the app to `/Applications`, try to open it once, then go to **System Settings → Privacy & Security** and choose **Open Anyway**. See [Apple's official instructions](https://support.apple.com/en-us/102445).

1. Download and unzip `SelfControl-Scheduler.zip`.
2. Move `SelfControl Scheduler.app` to `/Applications`.
3. Open the app. It appears as a spade icon in the menu bar.
4. Enable **Launch at login** if you want the scheduler to start with your Mac.

## Features

- Editable Monday-to-Sunday calendar
- Up to eight time windows per day
- Days can be enabled or disabled independently
- Automatic checks every 30 seconds and after wake from sleep
- Immediate manual retry with **Check Now**
- Colored status indicator for active, paused, pending, and error states
- Optional launch at login using Apple's `SMAppService`
- Built-in blocklist for Instagram, TikTok, Facebook, Netflix, LinkedIn, X/Twitter, and their common supporting domains
- Menu bar-only interface

## Requirements

- macOS 13 Ventura or later
- The official [SelfControl app](https://selfcontrolapp.com/) installed at `/Applications/SelfControl.app`
- An administrator account to approve new SelfControl blocks when macOS requests it

## How it works

The scheduler stays in the menu bar and evaluates the current weekly schedule every 30 seconds. During an active time window, it invokes SelfControl's bundled command-line tool with the included blocklist and the configured end time.

It never stores, reads, or transmits your administrator password. Authentication is handled entirely by macOS and SelfControl. SelfControl blocks cannot be stopped early by this companion app.

Status colors:

- Green: the SelfControl block is active or started successfully
- Orange: checking or waiting for authorization
- Yellow: attention is required or the schedule is disabled
- Gray: outside a configured time window
- Red: SelfControl is missing or an error occurred

## Build from source

Install Xcode, then run:

```bash
git clone https://github.com/Hxagow/selfcontrol-scheduler.git
cd selfcontrol-scheduler
./build.sh
```

The app is created at `dist/SelfControl Scheduler.app`. The build is ad-hoc signed for local use.

## Project structure

```text
Sources/                 SwiftUI application
Resources/               App icon and SelfControl blocklist
build.sh                 Reproducible command-line build
.github/workflows/       Continuous integration and tagged releases
```

## Privacy and security

- No analytics or telemetry
- No network requests made by the scheduler
- No password collection or storage
- Schedule data remains in local macOS `UserDefaults`
- Source code and release builds are produced by the same `build.sh` script

Security reports should follow [SECURITY.md](SECURITY.md).

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) before submitting changes.

## Acknowledgements

This is an independent companion project and is not affiliated with or endorsed by the SelfControl maintainers. SelfControl and its visual identity belong to their respective owners. Install and support the official project from [SelfControlApp/selfcontrol](https://github.com/SelfControlApp/selfcontrol).

## License

SelfControl Scheduler is available under the [MIT License](LICENSE). SelfControl itself is a separate project distributed under its own license.
