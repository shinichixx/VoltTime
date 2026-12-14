# Changelog

Older history: `docs/TESLAR.md` section 8 (kept there because Menu › Documentation shows it in the app). Read only when needed.

## Build 304 (14 Dec 2026)
- `sensor.teslar_electricity` (version 3) now also carries `months`: for every finished month since Sep 2026, the days with data and the month's meter figures (peak / off-peak import, export, car and home grid and solar) exactly as Utility Bill counts them (`EnergyStore.shareMonths`).
- Version 3 adds `cost`: Teslar's own home charging cost per month since Aug 2026 (this month so far included) as [car's share of the TNB bill, solar instalment share] (`EnergyStore.shareCosts`). Fleetly shows these exact figures.
- Also posts `sensor.teslar_sessions` (`ElectricityShare.publishSessionsIfNeeded`): every charge session since 15 Aug 2026 as [start, end, home 1 / away 0 / unknown -1, kWh from the wall, paid RM or -1]. Fleetly takes the energy, home / away and the public price from it, so its session list and any date range match Teslar.
- Why: Fleetly's Nov 2026 home charging cost was RM 307.83 vs Teslar's RM 307.02. Same TNB bill, threshold and holidays, but Fleetly only has hourly Home Assistant data for days older than 9 days, so its car / house split differed. Fleetly now uses these figures for closed months.

## Build 296 (14 Dec 2026)
- Charge curves are fetched in the background at app open / return to front (`ChargeLog.prefetchCurves`), only for finished sessions without a curve (`curveVersion < 2`), newest first, one request at a time with a 0.4 s pause. A failure (offline, rate limit) stops the run quietly; next open retries. One run at a time; a row opened mid-run joins the running read instead of starting a second. Storage and backup format unchanged (curves already live in `charges-history.json`).
- Why: the curve was read only when a row was opened, ~1 s wait. Now it is already on the phone.

## Build 295 (14 Dec 2026)
- Electricity settings are shared with Fleetly: Teslar posts AFA, TNB bills (calibration), thresholds, public holidays, rate parts and the solar instalment to Home Assistant as `sensor.teslar_electricity` (new `ElectricityShare.swift`). Set them up once here; Fleetly reads them.
- Why: Fleetly's home charging cost differed from Teslar's because Fleetly had no TNB bills. Posted whenever a setting changes, when the Energy page refreshes and something differs, and at least every 12 hours (Home Assistant forgets the entity on restart). Contains no VIN, address or token.

## Build 292 (13 Dec 2026)
- Housekeeping only: NOTES.md shortened, build summaries moved here. No app change.

## Build 291 (13 Dec 2026)
- My Home: a green sheen sweeps across the solar panels while generating (respects Reduce Motion).
- Settings › Roof Sweep (own page) has an on/off switch.

## Build 290 (13 Dec 2026)
- Fix: restored NSAllowsArbitraryLoads so Home Assistant works over http on raw IPs (home Wi-Fi and Tailscale).
- Why: the narrow ATS config in 289 (local networking + ts.net) blocked http://192.168.x.x and http://100.x (Tailscale); IP literals can't be whitelisted per host.

## Build 289 (13 Dec 2026)
Privacy and clean-up after the code audit.
- Backups no longer include VIN, home zone or HA addresses.
- Removed built-in home IP (kept once via `HARoute.migrateLegacyHome`).
- Plain http only for local/Tailscale addresses (reverted in 290).
- HA history WebSocket cap 64 -> 16 MB; OCM request deduplicated.
