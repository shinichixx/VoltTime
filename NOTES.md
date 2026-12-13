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

## Recent changes (builds 289-291; details in CHANGELOG.md)
- 289: audit. Backups exclude VIN, home zone and HA addresses (re-enter after restoring on a new phone); built-in home IP removed (`HARoute.migrateLegacyHome` keeps it once for existing setups); HA history WebSocket cap 16 MB; OCM request deduplicated.
- 290: ATS back to `NSAllowsArbitraryLoads` (see above).
- 291: My Home roof sweep (`SolarGlow.swift`): green sheen over the solar panels while solar > 50 W, speed/brightness scale with kW, 24 fps, static under Reduce Motion. Switch at Settings > Roof Sweep (`home.roofSweep`, default on, in backups). Only on the nine scenario photos. Untested on device: stripe width/brightness may need tuning.
- Not done: ~24 separate DateFormatters (low value); LocationPage/CarModel unsplit.
- 293: Energy page auto-refresh. While the Energy page is open on today and the app is in front, it tops up from Home Assistant once a minute (`EnergyView` `.task` loop calling `EnergyStore.refresh`, which also skips if the last read was under 60 s ago). Stops when the page is covered or the app backgrounds; returning to the front refreshes at once. Previously it refreshed only on opening the page or changing period/day. Not shown on past days (no new data). Untested on device.
- 294: Autogate uses only the phone's location. On press, `PhoneFix` takes one fresh CoreLocation fix (`requestLocation`, max 6 s, no continuous tracking; a cached fix under 15 s old is reused) and compares it with the home gate zone from Home Assistant. The Tessie car-location fallback was removed (builds 251-293 used it when the phone had no fix). If location is denied or no fix arrives, the confirm sheet says so (denied: points to Settings) and asks before opening. Info.plist `NSLocationWhenInUseUsageDescription` already existed. The gate icon dimming on the car page still uses the car position (display only, not the press). Untested on device.
