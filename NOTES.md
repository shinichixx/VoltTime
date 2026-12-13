# Teslar (VoltTime) – working notes

Sideloaded unsigned iOS app (iOS 17, SwiftUI, XcodeGen `project.yml`). CI is the only compiler. Full user-facing docs: `docs/TESLAR.md` (shown in-app, updated every build). History: `CHANGELOG.md`.

## Architecture
- Sources/App: pages + models (CarModel = Tessie/car, HomeModel/HALive/ImpactData = Home Assistant, Backup.swift = backup/snapshots). Sources/Core: charge maths.
- Services: Tessie (car), Home Assistant (HTTP + WebSocket, home Wi-Fi first via HARoute, Tailscale away), Tesla Fleet (Supercharger meter), Open Charge Map (chargers; one shared request in `OpenChargeMap`), Open-Meteo (elevation).
- File pickers: copy-mode UIDocumentPickerViewController via FilePicker.swift only.

## Privacy / storage rules
- Tokens, client ID/secret, charger key: Keychain only, never in backups.
- Backup settings = UserDefaults by prefix (Backup.swift `settingPrefixes`) minus `privateKeys` (VIN, home gate zone, HA addresses). New settings that identify the car or home must go in `privateKeys`.
- ATS: `NSAllowsArbitraryLoads: true` (Build 290). Narrow config (`NSAllowsLocalNetworking` + `ts.net`) broke plain-http HA on raw IPs (192.168.x.x and Tailscale 100.x) in Build 289, and IP literals can't be whitelisted per host.
- No analytics, no print/NSLog.

## Build 289 summary (audit)
- Backups no longer include VIN, home zone or HA addresses (re-enter/reselect after restoring on a new phone).
- Removed built-in home IP; `HARoute.migrateLegacyHome` keeps it once for existing setups.
- Plain http only for local/Tailscale addresses.
- HA history WebSocket cap 64 → 16 MB.
- OCM request deduplicated.
- Not done: ~24 separate DateFormatters (low value); big files LocationPage/CarModel unsplit.

## Build 290 summary (ATS fix)
- Build 289 restricted ATS to local networking + ts.net; Home Assistant then failed on http://192.168.0.211:8123 and http://100.78.53.119:8123 ("App Transport Security policy requires a secure connection").
- Restored `NSAllowsArbitraryLoads` so plain http to raw-IP HA hosts works again. Narrow options can't cover Tailscale CGNAT IPs reliably and CI can't device-test.

## Build 291 summary (solar panel sweep)
- My Home: a soft green sheen sweeps across the roof panels (FusionSolar style) while solar power is above 50 W; fades out when zero/unavailable.
- `SolarGlow.swift` draws one soft-edged curved wave (elliptical rings spreading from a source above the roof top right, radial gradient in a sideways-stretched space, so it mostly moves down the roof) filling the panel outlines (reuses `HouseTapAreas.solar`), travelling top-right → bottom-left (towards the inverter) in the cable-flow green (`PowerFlowOverlay.green`); speed (6.5 s cycle at a trickle → 2.5 s at 6 kW) and brightness scale with kW, with a short dark rest each cycle, copied from FusionSolar, brightness scales with kW.
- Uses the solar reading `MyHomeModel` already fetches; no new polling. 24 fps timeline, paused when page hidden/app inactive; static tint under Reduce Motion.
- Settings › Roof Sweep page (row in Home Settings) has the switch (`home.roofSweep`, default on, included in backups) turns it off.
- Only drawn on the nine scenario photos. Untested on device (CI-only): stripe width/brightness may need tuning.
