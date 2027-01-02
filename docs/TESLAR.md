# Teslar – how the app works

**Current build: 295 · 14 Dec 2026**
This document is updated with every build. Repo: `shinichixx/VoltTime` (bundle and build ID stay "VoltTime"; the app and the .ipa are named Teslar).

---

## 1. About Teslar

An iPhone app for the Tesla Model 3 "Ultra Rouge" and the home in Kuantan, styled like the Tesla app. Four pages, swiped left and right:

| Page | What it shows |
|---|---|
| **My Car** (opens first) | The car from Tessie: battery, charging, controls, climate, tyres, security, location, battery health, charging history and cost |
| **My Home** ("Home IM2 Kuantan") | Live house photo with solar / home / grid / vehicle power flow, weather sky, Energy, Impact and Settings (rate plan, vehicle charging modes, bill calibration) |
| **Simulation** | What-if calculators for home and public charging; nothing is sent anywhere |
| **Trip Calculator** | (build 322: cost bars, route strip with hills and charging stops, one Settings row) Pick a destination on the map (up to 10 stops, optional return home); there is no distance slider. Two modes: **My driving** (your Wh/km of the last 90 days, the same as Navigate, plus the hills) shows what the trip costs against the petrol car; **Petrol match** shows the max Wh/km and max speed that still cost no more than the petrol car. Both use the Apple Maps route, Open-Meteo hills and real DC chargers (Open Charge Map) in the Charging plan. Charging plan options (build 326): **Charge at destinations** (top up where you stay, fewer road stops) and **Fast charging only** (arrive low, leave early, quickest plan). Settings: petrol car, EV charging rates and efficiencies, battery, and up to 10 speed/consumption samples |
| **Trip Calculator, Town** | (build 336) Switch Town / Travel under the title. Town: three sliders (Tesla Wh/km, Mazda km/L, distance) and two boxes: what the trip costs in the Tesla (Solar / Night charging) against the Mazda CX-3, in RM and sen/km, cheaper one highlighted. Settings: tariff, solar/night, vehicles, slider defaults, how costs are worked out. Travel is the route planner above; its My driving / Petrol match choice is the Cost figures row. |

The ☰ Menu (on My Car and My Home) holds My Products, **Connection**, Notifications, **Backup** and **Documentation** (this text).

---

## 2. Connections

### Car

| Connection | What it's for | Credential |
|---|---|---|
| **Tessie** | Everything about the car: state, battery, location, tyres, drives, charges, history, battery health, commands. Reads Tessie's saved copy, so opening Teslar never wakes the car; only buttons do. HTTPS to api.tessie.com | Token · Keychain |
| **Tesla Fleet API** | Supercharger history only: the meter's Energy Delivered and the amount billed. Own sign-in, separate from Home Assistant's | Client ID · Keychain |
| **S3XY Commander** | Cell balance, over the car's Wi-Fi "S3XY_OBD" (UDP 192.168.4.1:1338) while Teslar is open | Car Wi-Fi |

### Home

| Connection | What it's for | Credential |
|---|---|---|
| **Home Assistant** | Solar, grid, home and Wall Connector power, energy history, weather, solar forecast, Tuya meter, charging automations. Home Wi-Fi address first (the one you type), Tailscale when away | Token · Keychain |

Home Assistant itself reaches Tessie, the Tuya meter, the Wall Connector, the Huawei inverter, Solcast and Pirate Weather; Teslar only reads Home Assistant for those.

### Maps & trips

| Connection | What it's for | Credential |
|---|---|---|
| **Open Charge Map** | Charger sites on the map, the nearby count, charging stops on trips | API key · Keychain |
| **Open-Meteo** | Elevation along a trip route | No key |
| **Waze** | Navigation to the vehicle (opens the Waze app) | App link |

### Backup

| Connection | What it's for | Credential |
|---|---|---|
| **iCloud Drive** | One backup file you save or restore, with a weekly reminder | Files |

---|---|---|---|---|
| 1 | **Tessie** (api.tessie.com) | Everything about the car: state, battery, location, tyres, drives, charges, state history, battery health, commands | HTTPS REST | Tessie token, **Keychain** |
| 2 | **Home Assistant** | House power (solar, grid, home, Wall Connector), energy history, weather, solar forecast, charging-mode automations, Tuya meter | HTTPS / WebSocket. Home Wi-Fi address first (the one you type), Tailscale address when away | HA long-lived token, **Keychain** |
| 3 | **Tesla Fleet API** (build 256) | Supercharger history only: meter "Energy Delivered" and amount billed | HTTPS REST, OAuth sign-in with your own developer app | Client ID / Secret / tokens, **Keychain** |
| 4 | **S3XY Commander** | Cell balance (cell voltage gap) | Car's Wi-Fi "S3XY_OBD", UDP `192.168.4.1:1338` (Panda feed) | none |
| 5 | **Open Charge Map** | Charger sites on the map, nearby count, charging stops on trips | HTTPS REST | API key, **Keychain** |
| 6 | **Open-Meteo** | Elevation along a trip route | HTTPS REST | none (no key) |
| 7 | **Waze** | Navigation to the car (opens the Waze app) | App link only | none |
| 8 | **iCloud Drive** | Backup file you save / restore | iOS "save a file" screen | none |

Home Assistant itself reaches Tessie, the Tuya meter, the Wall Connector, the Huawei inverter, Solcast and Pirate Weather; Teslar only reads Home Assistant for those.

---

## 3. Data fetched

### 3.1 Tessie

Reads use Tessie's saved copy of the car, so **opening Teslar never wakes the car**; only buttons (commands) do.

| Data | Endpoint | When |
|---|---|---|
| Car state | `/{vin}/state` | Every **15 s** for a short while after a command, **20 s** while charging, **60 s** while awake, **5 min** while asleep. Only while a car page is open. Waits 5 → 15 → 30 → 60 s while Tessie can't be reached |
| Battery (pack temp, voltage, energy left) | `/{vin}/battery` | On the Battery page, while charging or warming the pack, otherwise at most every 5 min |
| Location (address) | `/{vin}/location` | On the Location page, while driving, after moving 150 m, otherwise at most every 10 min |
| Battery health (today) | `/battery_health` | Once a day |
| Battery capacity history | `/{vin}/battery_health?from&to` | Once a day, only readings since the last read (build 254) |
| Charges | `/{vin}/charges` | On launch / return from background (≥ 60 s apart): from 36 h before the last read. Full re-read once in builds 254 and 256 to pick up battery % and Tessie's energy used |
| Drives | `/{vin}/drives` | Same as charges |
| State history (5-min) | `/{vin}/states` | Charge Level / vehicle use graphs: only what's new since the last reading; older history once, newest first |
| Charge Curve (build 257) | `/{vin}/states` (30 s steps): battery %, charger power, current, hottest module | **Once per session** (home and public). Build 296: read in the background every time Teslar opens or returns to the front (finished sessions without a curve, newest first, one at a time); opening a row reads it only if that hasn't happened yet. Kept for good. Sessions read by build 256 are read once more (times were missing) |
| Tyre pressures | `/{vin}/tire_pressure` | At most every 15 min, only what's new |
| Commands | `/{vin}/command/…`, `/{vin}/wake` | Only when you press a button |

### 3.2 Home Assistant

| Data | How | When |
|---|---|---|
| Live values (power, grid current, charging mode, weather, sun…) | One WebSocket link (`subscribe_entities`) | Pushed on every change while a page needs it; link closes after 1 min unused and when Teslar goes to the background. Without the link: plain requests every 5 s (backing off to 60 s when unreachable) |
| Energy history (solar, import, export, vehicle) | Recorder statistics | Last ~10 days in **5-minute** steps, older in hourly steps; read once and kept; each refresh (≥ 60 s apart) reads only what's new |
| Tuya meter power for a home charge (build 254) | History API, every reading | **Once per home session**, within 10 days of it (HA keeps 10 days). 15 s timeout; one failure stops the rest until next visit; sessions with no readings aren't asked again. Older sessions use the saved 5-min / hourly energy |
| Home grid amps and cable temperature for a home charge (build 297) | History API: `sensor.grid_current` (net grid amps at the meter, as |A|; build 300 briefly used whole-house load) and `sensor.tesla_wall_connector_tuya_meter_temperature` | **Once per home session**, in the background when Teslar opens (and when its page opens), only for sessions not yet stored and still within Home Assistant's ~10 days. Kept for good in `charges-history.json` (backups) |
| Grid current peak import (build 277) | Recorder 5-minute max of `sensor.grid_current`, then the History API for that block (exact minute) | **Every app open**: each of the last 10 days not yet saved, one peak per day, **kept for good**. Longer or older periods use recorder statistics (hourly / daily / monthly), with the saved days giving the minute |
| Solar forecast | Solcast sensors | One forecast a day, kept for good |
| Charging plan / helpers | Services on the `volttime_*` helpers | When you change a setting |

### 3.3 Tesla Fleet API (build 256)

- Signed in from **Menu › Connection › Tesla** with your developer app's Client ID and Secret. Redirect URL defaults to Home Assistant's `https://my.home-assistant.io/redirect/oauth` (Teslar catches it, it never opens).
- Reads `/api/1/dx/charging/history` **at most once an hour, only while a Supercharger session has no Tesla record yet**, from the last read (all of Tessie's history the first time). Matched to Tessie's sessions by start time (within 20 min).
- Access token renewed about every 8 h. Tesla's refresh tokens work once each, so Teslar keeps its **own sign-in**, separate from Home Assistant's Tesla Fleet integration.
- **Not signed in:** public sessions use Tessie's figures.

### 3.4 Others

| Connection | When |
|---|---|
| S3XY Commander | Listens while Teslar is open; hard (every second) only for a minute after opening, after a Wi-Fi change, or on the Battery page. One parked reading a day plus the highest gap on the road |
| Open Charge Map | Map: sites reused for 30 min; nearby list changes after ~1 km. While driving: a 25 km area centred 10 km ahead, new area only at 15 km from its centre or after 24 h, at most one request a minute |
| Open-Meteo | One request per new trip destination |

---

## 4. Data on this iPhone

All in **Application Support** (private to the app), following Apple's guideline. History is **read once and kept for good**; each source remembers how far it got (`sync.*` marks) and only reads what came after.

| File | What | Size (approx.) | In backup |
|---|---|---|---|
| `energy.plist` / `energy-today.plist` | Energy per day (5-min or hourly slots) | ~280 KB a year | ✔ (today's file isn't) |
| `vehicle-history.plist` / `vehicle-today.plist` | Battery % and energy used per 5 min | ~1.4 KB a day | ✔ |
| `charges-history.json` | Every charge session, drives, capacity readings, home Tuya measurements, Supercharger records, public power curves | < 1 KB per session | ✔ |
| `battery-history.json` | Battery health and cell balance | small | ✔ |
| `history-fusionsolar.json` | FusionSolar daily solar / import / export, 1 Dec 2025 – 31 Aug 2026 (before Home Assistant); a day Home Assistant has wins. Totals only: no Day curve, no peak / off-peak. Restore adds missing days; Re-download History never touches it | ~10 KB | ✔ |
| `wallconnector-sessions.json` | Wall Connector home sessions from the Tesla app export (from 15 Aug 2026): start, minutes, kWh. Fill the Vehicle share only on days with no vehicle energy recorded (Tuya meter reached Home Assistant in late Sep 2026). Restore adds missing sessions | ~5 KB | ✔ |
| `solar-forecast.json` | One forecast a day | small | ✔ |
| `recents.json`, `elevation.json`, `car-state.json` | Location recents, trip elevation, last car state | small | rebuildable |
| Settings (not the VIN, home gate zone or Home Assistant addresses: those stay on this phone; `tariff.`, `home.`, `car.`, `profile.`, `gridPeaks.`…) | Rate plan, AFA (bill rates from Dec 2025), General-tariff months (`tariff.generalMonths`), bill calibration, holidays, destinations, tyre log, grid current peaks… | small | ✔ |
| **Keychain** | Tessie, Home Assistant, Open Charge Map, Tesla Fleet credentials | — | ✘ never |

**Backup:** one compressed file saved to iCloud Drive (weekly reminder; tapping it opens Backup & restore). On the phone: one compressed snapshot a day (last 3) and one before every restore, in `Application Support/Snapshots`, excluded from iCloud backup.

**Re-download History** (Menu › Connection) reads everything again from the start (Home Energy also clears the grid current peaks).

---

## 5. How figures are worked out

| Figure | Method |
|---|---|
| **Utility Bill** | TNB Domestic ToU / NEM 3.0, monthly AFA and threshold, public holidays off-peak, from the CT clamp's import / export. Home and Vehicle share by grid energy |
| **Home charging cost** | Vehicle's share of the grid bill + solar instalment × (vehicle's direct solar share + its grid share × export share). Each home session gets a share by **kWh from the wall** (Tuya meter) |
| **Vehicle before the Tuya meter** | Days with no vehicle energy get the Wall Connector sessions: spread over the 5-min / hourly slots they ran in (house = total use − Wall Connector, capped at the day's use); on FusionSolar days the 7 am – 7 pm part counts as solar |
| **Energy Value (before Sep 2026)** | General-tariff months: Solar Payback's month saving, shared out to each day by its solar. Impact and Energy start from 1 Dec 2025; Time-of-Use and Utility Bill start in Sep 2026 |
| **Solar Payback** | Impact › Lifetime card and page. Each month since the package's first month: TNB bill without solar (all use from the grid, nothing exported, that month's AFA / threshold, incentive, taxes, higher rate above 1,500 kWh) − bill paid (TNB amount from Utility Bill Calibration, else the app's estimate; NEM credit carried within the year, lost on 31 Dec). Payback month = price still to recover ÷ average saving of the last 12 finished months; Return / year = that × 12 ÷ price; vs Instalment = saved − instalments paid. Dec 2025 – Aug 2026 (General tariff 27.03 sen, before Home Assistant) from the TNB bills and FusionSolar, editable in Utility Bill Calibration |
| **Shared with Fleetly** (build 295) | AFA, TNB bills (Utility Bill Calibration), thresholds, public holidays, rate parts, the solar instalment and each finished month's meter figures (build 304) are posted to Home Assistant as `sensor.teslar_electricity` when they change, when Energy refreshes and at least every 12 hours. Fleetly reads them, so electricity is set up only here. No VIN, address or token is included |
| **Solar instalment** | Menu › My Products › Home › Solar Instalment (also editable on Home Charging Cost) |
| **Used (home)** | Tuya meter power between the exact power-on and power-off nearest Tessie's start / end, so preconditioning before or after is left out |
| **Used (Supercharger)** | Supercharger meter "Energy Delivered" (Tesla Fleet); Tessie's energy used until signed in |
| **Added** | Battery % gained × usable capacity. Usable = Tessie capacity (buffer included) nearest the session × 95.5% |
| **Efficiency** | Added ÷ Used, for charges of at least 5% and 2 kWh |
| **Grid current** | Huawei meter on the incoming supply (import +, export −). My Home's GRID adds the amps from 40 A: white, orange above 50 A, red above 60 A (main DB 63 A). Energy › Grid shows the period's peak import with its time ("Vehicle charging" when the Wall Connector was drawing) and a bar against 63 A that fades to amber at 50 A and red at 60 A |
| **Charge Curve** | One graph over time from Tessie states every 30 s: charge level, **kW** on DC (Superchargers, or any session above 22 kW) or **A** at home and AC chargers, and the hottest module's temperature. Tiles: Peak Power (with battery %) or Peak Amps, and Peak Temp. No averages. Graph runs edge to edge like Energy (scale inside the right edge); legend "Charge % · Power kW (or Amps A) · Battery temp °C" above it, showing the readings while you tap and hold (native long-press, so the page scrolls freely). Drawn from at most ~120 points per curve; worked out once when the page opens |

---

## 6. Home Assistant package

File: `homeassistant/volttime.yaml`.

Helpers `input_*.volttime_*` and automations that do the actual charging work: plan tonight's charge, ask where you're going tomorrow (10 pm default = destination 1), reminders, re-plan on limit change, make sure charging started, re-arm on unplug (parks the car's schedule at the ready time; Friday and Saturday mornings at 10 am), Trip charge (plan / start / check by Wall Connector power / finish), morning reset. The Tesla Charging – Controller automation runs the Off / Routine / Excess Solar / Fast modes. Teslar only sets the helpers.

---

## 7. Building

Push to `main` → GitHub Actions (`.github/workflows/build.yml`) on the newest Xcode → self-check → unsigned `Teslar_buildNNN.ipa` published as release `build-NNN`. Build number: `CURRENT_PROJECT_VERSION` in `project.yml`; release date: `VTReleaseDate`.

---

## 8. Build history

| Build | Date | Change |
|---|---|---|
| 306 | 14 Dec 2026 | Charge Curve: axis figures glow like the Energy graph, so they stand out over the curves |
| 305 | 14 Dec 2026 | Home Load: scales now truly put each peak at 3/4 of the height or higher (top = peak ÷ 0.75 rounded down); axis figures glow like the Energy graph |
| 304 | 14 Dec 2026 | Shared with Fleetly: each finished month's meter figures are posted too, so Fleetly's closed-month home charging cost matches Teslar to the sen |
| 303 | 14 Dec 2026 | Session page: always a gap between a tile's label and the next tile's icon (longer names Peak Charge Amps / Peak Battery Temp) |
| 302 | 14 Dec 2026 | Charge Curve tiles renamed Peak Charge Amps / Peak Battery Temp; Home Load scales fit so each curve's peak reaches at least 3/4 of the graph height |
| 301 | 14 Dec 2026 | Home Load back to net grid amps (what the 63 A main fuse sees, import or export as |A|; lower than the car's amps by day when solar covers the load); sessions read again |
| 300 | 14 Dec 2026 | Home Load shows the whole house's amps (solar + grid, from House Total Consumption ÷ grid voltage) instead of net grid current, which falls below the car's amps whenever solar is producing; sessions are read again |
| 299 | 14 Dec 2026 | Home Load: the cable temperature curve is drawn smooth instead of in whole-degree steps (readings and peak unchanged) |
| 298 | 14 Dec 2026 | Home Load scales fit each session (amps up to 1.3 × the peak, cable from its own range); the 63 A fuse and 70 °C cable limit lines appear only when the scale reaches them (peak above ~45 A / cable above ~55 °C) |
| 297 | 14 Dec 2026 | Home sessions: new **Home Load** section under Charge Curve. Peak grid amps with its time (orange above 50 A, red above 60 A; main fuse 63 A) and peak cable temperature (main DB to Wall Connector; orange above 60 °C, red above 70 °C), above one graph of both with dashed 63 A fuse and 70 °C limit lines (cable scale 30–70 °C) |
| 289 | 13 Dec 2026 | Privacy and leaner code: backups no longer carry the VIN, home gate zone or Home Assistant addresses; no built-in home address (existing setups keep theirs); plain http only for home-network and Tailscale addresses; Home Assistant message cap 64 → 16 MB; one shared Open Charge Map request |
| 288 | 12 Dec 2026 | Impact: the Time-of-Use card keeps the same height on every date and period, with or without usage |
| 287 | 12 Dec 2026 | My Car: new full-screen car photos (parked, plugged in, driving), edge to edge from the top of the screen and fading into the page below the icon row; charging line, asleep headlight and driving animation (wheels, dotted lane lines, wind) redrawn for the new photos |
| 286 | 11 Dec 2026 | My Car in Drive: speed on the status line (phone GPS, else Tessie’s), tracked only while My Car is on screen; phone ignored if two Tessie positions are over 2 km from where it was at those moments |
| 282 | 11 Dec 2026 | Stopped in D / R / N: clean photo with driver, no trail or dust, still dotted road line that moves off with the car |
| 281 | 11 Dec 2026 | Driving animation follows the phone’s GPS speed (else Tessie’s); trail follows the road’s perspective; faint wake; motion-blurred wheels; still at 0 km/h |
| 280 | 11 Dec 2026 | Energy day graph smoothing (My Home › Settings › Energy Graph: Off / Light / Medium, Light by default); drawing only, tapped values and totals unchanged |
| 279 | 10 Dec 2026 | My Car › Charging grey text: "Charges from excess solar" (Routine, outside charging hours) and "Charges from excess solar only" (Excess Solar) |
| 278 | 10 Dec 2026 | Solar Forecast (today): Today / Tomorrow switch; Today shows hourly actual solar bars against the forecast line, with Actual so far and % of forecast; Tomorrow shows its forecast and peak time |
| 277 | 10 Dec 2026 | Each day's peak grid import saved to the minute when Teslar opens and kept for good (restore adds missing days); Grid Current redesigned in Tesla style; peak export removed |
| 275 | 10 Dec 2026 | Built-in copy of the TNB bill figures, FusionSolar days and Wall Connector sessions removed from the code: they come only from the app's saved data and backups |
| 274 | 10 Dec 2026 | My Car amps bar: only the latest value is sent, 1 s after the last tap; the amps reading (e.g. 7/32A) changes once the car confirms |
| 273 | 10 Dec 2026 | Imported history is now your own data: FusionSolar days and Wall Connector sessions copied once into `history-fusionsolar.json` / `wallconnector-sessions.json`, and the bills' AFA, thresholds, General-tariff months and Sep – Nov calibration into the saved settings — all in backups and restored with them (missing entries only). The built-in copy is used only to fill gaps and goes in a later build |
| 272 | 9 Dec 2026 | Vehicle share from 15 Aug 2026: Wall Connector sessions built in and used on days the Tuya meter has nothing (late Aug – Sep), so house use = total − Wall Connector; Energy, Utility Bill Home / Vehicle share, Home Charging Cost and Vehicle on Solar follow |
| 271 | 9 Dec 2026 | Impact › Day on a FusionSolar day (before Sep 2026): Energy Value shows the day's total with "No hourly data · before Home Assistant" instead of RM 0.00; "TNB Domestic General" shown for periods before Sep 2026; Utility Bill Calibration filled in from the Sep – Nov 2026 TNB bills (meter export, September not used for calibration; entries made in the app win); Solar Payback (i) redesigned: cards with live figures (saving equation, bill without solar, TNB / Est., NEM credit timeline, payback and return maths, data sources) |
| 270 | 9 Dec 2026 | FusionSolar daily history (Dec 2025 – Aug 2026) built in: Impact (Lifetime, Self-Powered, Energy Value) and Energy Week / Month / Year bars now start 1 Dec 2025; General-tariff months valued as in Solar Payback |
| 269 | 9 Dec 2026 | Solar Payback: Impact › Lifetime card (paid back %, payback month, return / year, vs instalment) and page with every month's saving since Dec 2025; General-tariff bill maths (self-checked against the Jan and Mar 2026 bills); Dec 2025 – Aug 2026 months from TNB bills / FusionSolar in Utility Bill Calibration; bill AFA rates Dec 2025 – Nov 2026 and the 800 kWh threshold (Sep – Dec 2026) built in |
| 261 | 9 Dec 2026 | Session page: smoother scrolling (native long-press, curves and cost worked out once, graph thinned and redrawn on its own); Charge Curve edge to edge with legend above; "169 kW · 36%" tile |
| 260 | 8 Dec 2026 | Grid current peaks of finished periods read once and kept for good (in backups); only the running period is re-read |
| 259 | 8 Dec 2026 | Grid amps: shown beside GRID kW on My Home from 40 A (orange above 50 A, red above 60 A); Energy › Grid "Grid Current" section with peak import / export and main DB 63 A bar |
| 258 | 8 Dec 2026 | Documentation in the app (Menu › Documentation, read from this file shipped with each build). Charge Curve: charge level and temperature drawn as smooth ramps, home / AC amps kept in real steps, DC kW averaged over ~3 min and smoothed |
| 257 | 8 Dec 2026 | Charge Curve: one graph (charge level, kW on DC / A on home and AC, hottest-module temperature) for every session, Peak tiles only, tap and hold; Supercharger "Session" tile (plug-in to unplug, Tesla); averages removed |
| 256 | 8 Dec 2026 | Public sessions: Energy (Used from Supercharger meter or Tessie, Added, Efficiency), Power Curve, Battery Temperature. Tesla Fleet sign-in (Menu › Connection › Tesla). Public cost uses Tesla's bill when read. This documentation |
| 255 | 8 Dec 2026 | Leaner measuring: one HA failure stops the rest, no retry for sessions without readings, power graph in 10 W steps, shared formatters |
| 254 | 8 Dec 2026 | Charge session page: Tuya meter Used, battery-% Added, Efficiency, Loss, Charge Level with wall power; home cost shared by kWh from the wall |
| 253 | 7 Dec 2026 | Power saving: live HA link, shared refresh loops, offline backoff, 60 fps animations resting when hidden, fewer Tessie / GPS / S3XY wake-ups |
