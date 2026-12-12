# Teslar (VoltTime) – working notes

Sideloaded unsigned iOS app (iOS 17, SwiftUI, XcodeGen `project.yml`). CI is the only compiler. Full user-facing docs: `docs/TESLAR.md` (shown in-app, updated every build). History: `CHANGELOG.md`.

## Architecture
- Sources/App: pages + models (CarModel = Tessie/car, HomeModel/HALive/ImpactData = Home Assistant, Backup.swift = backup/snapshots). Sources/Core: charge maths.
- Services: Tessie (car), Home Assistant (HTTP + WebSocket, home Wi-Fi first via HARoute, Tailscale away), Tesla Fleet (Supercharger meter), Open Charge Map (chargers; one shared request in `OpenChargeMap`), Open-Meteo (elevation).
- File pickers: copy-mode UIDocumentPickerViewController via FilePicker.swift only.

## Privacy / storage rules
- Tokens, client ID/secret, charger key: Keychain only, never in backups.
- Backup settings = UserDefaults by prefix (Backup.swift `settingPrefixes`) minus `privateKeys` (VIN, home gate zone, HA addresses). New settings that identify the car or home must go in `privateKeys`.
- ATS: no arbitrary loads. `NSAllowsLocalNetworking` + `ts.net` exception allow plain http for HA. A Tailscale/HA host with another public name needs https.
- No analytics, no print/NSLog.

## Build 289 summary (audit)
- Backups no longer include VIN, home zone or HA addresses (re-enter/reselect after restoring on a new phone).
- Removed built-in home IP; `HARoute.migrateLegacyHome` keeps it once for existing setups.
- Plain http only for local/Tailscale addresses.
- HA history WebSocket cap 64 → 16 MB.
- OCM request deduplicated.
- Not done: ~24 separate DateFormatters (low value); big files LocationPage/CarModel unsplit.
