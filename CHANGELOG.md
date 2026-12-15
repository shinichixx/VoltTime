# Changelog

Older history: `docs/TESLAR.md` section 8 (kept there because Menu › Documentation shows it in the app). Read only when needed.

## Build 309 (15 Dec 2026)
- 309: Grid Current prefetch. At app open and return to front, `GridPeakSync.prefetch()` reads the peak grid amps for today, this week, this month and this year (HA statistics, cached in `GridPeakSync` memory, finished periods saved as before) after the daily-peak sync. `GridCurrentSection.load()` shows a cached value at once (`GridPeakSync.cached`) instead of "Reading from Home Assistant…". The statistics read moved from the view into `GridPeakSync.statistics`. Why: Ridhuan waited on the Energy page for Grid Current. Past weeks/months/years still read on first view (then saved). Untested on device.
- 309 (all pages): app open / return to front also runs `TyreLog.refresh` (Tessie tyre history, own 15 min throttle) and `RecentPlaces.sync`, so Tyre and Location pages open ready. Audit result: Energy/Impact (`EnergyStore.refresh`), Home (`HomeModel`/`MyHomeModel`), charge sessions curves/home load, vehicle history, electricity share, Grid Current already synced at open. Still read on demand by design: charger search (depends on map position), route/climb/drive lookups, past periods.

## Build 307 (15 Dec 2026)
- Charge session graphs read together. Tap and hold on Charge Curve or Home Load shows the white line, dots and a Solar-style box (summary time, icon over value: battery %, amps, battery temp / grid amps, cable temp) on BOTH graphs at the same moment (`ChartHold.swift`: one shared hold time, `ChartReadingBox`). A graph with no reading at that time (outside its range) shows nothing. The box replaces the legend in a 62 pt space above each graph (replaces the one-line text readout). Why: Ridhuan wanted the Energy/Solar look and to compare car and home at one moment. Untested on device (box position above the graph may need tuning).

## Builds 297-306 (14 Dec 2026): Home Load
- 297: Home Load on home charge sessions. `ChargeLog.prefetchHome`/`readHome` (ChargeSessionPage.swift) read `sensor.grid_current` (Huawei meter, same entity My Home checks against the 63 A fuse) and `sensor.tesla_wall_connector_tuya_meter_temperature` (cable, main DB to Wall Connector) from HA history once per finished home session (only within HA's ~10 days; at app open and when the page opens). 30 s steps (highest grid reading per step), stored as `homeT/homeA/cableC` + `gridPeakA/cablePeakC/homeVersion` in `charges-history.json`, so backups carry them (`keep()` on merge). New "Home Load" section under Charge Curve (`HomeLoadChart.swift`): Peak Grid Amps (with its time; orange >50 A, red >60 A) and Peak Cable Temp (orange >60 °C, red >70 °C) above one graph: grid amps (blue = Energy Home, 0-70 A), cable (red = Energy Car, 30-70 °C scale, 33-56 °C seen), dashed "63 A fuse limit" and "70 °C cable limit" lines (labelled on the graph, not in the legend; "63 A fuse limit" sits under its line and glows if a curve runs through it). Charge Curve itself is unchanged. Sessions older than 10 days stay without data. Untested on device.
- 298: Home Load scales are flexible (a real session peaked at 15 A, so the fixed 0-70 A / 30-70 °C scales left it flat at the bottom). Amps: top = peak x 1.3 in steps of 10 (min 20); from a 45 A peak the top is 70+ so the 63 A fuse line is in view. Cable: own range in 5 °C steps (min span 10); from 55 °C the top is 70+ so the 70 °C limit is in view. A limit line and its label are drawn only when inside the scale; the top axis label is shown unless both limits are visible. Untested on device.
- 299: Home Load cable curve drawn smooth. The sensor reports whole degrees, so the line was a staircase; it now uses one point per level (middle of each step) with a monotone curve, like the Charge Curve's battery temp. Tap and hold and the peak figure still use the real readings. Untested on device.
- 300: Home Load amps are now the whole house, not net grid. Cause of Ridhuan's "grid amps lower than the car's amps": `sensor.grid_current` (Huawei meter) is net of solar (negative = exporting; the app clamped that to 0), so by day it can sit far below the car's amps (10 Dec 13:15: solar 3.4 kW, grid -1.4 kW, car 3 kW). Now amps = `sensor.house_total_consumption` (kW, = solar + grid, no battery) x 1000 / `sensor.tesla_wall_connector_grid_voltage` (240 V if missing), highest reading per 30 s; falls back to `sensor.grid_current` only if the house load has no readings. `homeVersion` 2; sessions with version < 2 are read again (within HA's 10 days). Tiles/legend say "Peak Home Amps"/"Home load A". This is the conservative number for the 63 A fuse (the fuse only sees net import, which is lower by day). Untested on device.
- 301: Home Load tracks NET grid current again (Ridhuan's choice, replaces build 300's whole-house amps). `sensor.grid_current` at the meter, as |A| (import and export both load the 63 A main fuse; exporting solar shows as amps too), highest per 30 s. By day it is lower than the car's own amps because solar covers part of the load: expected, not a bug. Tiles/legend "Peak Grid Amps"/"Grid A". `homeVersion` 3; older reads are redone (within HA's 10 days). Untested on device.
- 302: Charge Curve tiles say "Peak Charge Amps" (DC stays "Peak Power") and "Peak Battery Temp". Home Load scales now put each curve's peak at >= 3/4 of the height (amps top = peak / 0.75 in steps of 5, min 10; cable range from its own min, same rule), replacing 298's "1.3 x peak, min 20 A" so low sessions are not flat. Limit lines still only when inside the scale (fuse from a ~47 A peak, cable limit from ~60 °C). Untested on device.
- 303: Session page tiles keep a gap before the next tile's icon: 16 pt column spacing, 12 pt trailing padding on the text, labels may shrink to 70% (long names like Peak Battery Temp / Peak Charge Amps sat against the neighbouring icon). Untested on device.
- 305: Home Load really fills 3/4: build 302 rounded the top up to the next 5 (15.4 A peak gave a 25 A top, peak at 61%); now top = peak / 0.75 rounded DOWN to a whole number (>= peak + 1, min 6), same for the cable range. Axis figures get `chartLabelGlow()` (page-colour glow, as on the Energy graph) so they read over the curves. Untested on device.
- 306: Charge Curve axis figures (40 A, 30, 20...) get the same page-colour glow as Home Load and Energy (`chartLabelGlow()`). Untested on device.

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
