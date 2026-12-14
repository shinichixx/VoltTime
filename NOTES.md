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
- 294: Roof sweep stops while My Home is Offline. `SolarGlowOverlay` gets `offline`; if a pass is running it plays to its end (incl. the short dark rest), then `SweepClock` parks at phase 0 and the timeline pauses; no new pass starts until Home Assistant answers again, then it resumes by itself. Why: stale solar figures kept the roof "generating" with no live data. Untested on device.
- 295: Electricity settings shared with Fleetly. `ElectricityShare.swift` posts AFA, calibration (TNB bills), thresholds, holidays (fixed + typed, last/this/next year), rate parts and solar instalment to `sensor.teslar_electricity` via `HAClient.setState` (POST /api/states). Triggers: `Tariff.reload()` (4 s debounce), `EnergyStore.refresh`, and every 12 h (HA forgets REST-made entities on restart). Hash stored under `share.` (not in backups). Why: Ridhuan wants to set electricity up only in Teslar and have Fleetly follow, so both show the same home charging cost. Fleetly side: see its NOTES.md build 64. Untested on device.
- 296: Charge curves prefetch. On app open and return to front, `ChargeLog.prefetchCurves` reads Tessie states for every finished session lacking a curve (`curveVersion < 2`), newest first, one at a time, 0.4 s apart; already-saved ones are never re-downloaded. Errors/rate limits end the run quietly, next open retries; concurrent reads of one session are shared (`curveReads`). Curves already sit in `charges-history.json`, so backup format is unchanged. Why: opening a row waited ~1 s on Tessie. Untested on device; first run after update may take a while with many old sessions.
