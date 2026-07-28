# Changelog

All notable changes to this project are documented here.

## 1.5.2 — 2026-07-28

- Detect whether a SelfControl authorization process is still open
- Retry automatically after five minutes only when the previous authorization window has closed
- Persist the pending authorization process across scheduler restarts
- Prevent both automatic and manual retries while an authorization window remains open

## 1.5.1 — 2026-07-23

- Prevent duplicate automatic authorization prompts within the same time window
- Remember an attempted window across app restarts and wake events
- Keep **Check Now** as the explicit way to retry a cancelled authorization

## 1.5.0 — 2026-07-22

- Publish the project in English for public use
- Add a colored status indicator
- Add a dedicated macOS app icon
- Support editable weekly schedules with up to eight time windows per day
- Add launch-at-login support
- Bundle a social-media and streaming blocklist
