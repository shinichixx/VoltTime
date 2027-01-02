# Teslar (VoltTime) – working notes

Sideloaded unsigned iOS app (iOS 17, SwiftUI, XcodeGen `project.yml`). CI is the only compiler. Full user-facing docs: `docs/TESLAR.md` (shown in-app, updated every build). History: `CHANGELOG.md`.

## Architecture
- Every swipe page (My Car, My Home, Charge Calculator, Trip Calculator) uses the same title/subtitle block (`PageTitle` size/kerning/top, subtitle 15 pt at 54 pt, left at 7% + inset), and scrolled rows fade out under the top instead of a hard cut. New pages must copy this.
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
- 297-306 Home Load (home charge sessions; thread "Add home grid amps and cable temp"): new "Home Load" section under the Charge Curve (`HomeLoadChart.swift`, reads in `ChargeLog.prefetchHome/readHome`). Why: the main DB fuse is 63 A and Ridhuan wants the highest grid amps and the cable (main DB to Wall Connector) temperature of each charge.
  - Data: HA history once per finished home session (only within HA's ~10 days; at app open and when the page opens), 30 s steps, saved in `charges-history.json` (`homeT/homeA/cableC`, `gridPeakA/cablePeakC`, `homeVersion` 3), so backups carry it and `keep()` restores it.
  - Amps = NET grid current `sensor.grid_current` as |A| (import and export both load the fuse). By day it sits below the car's amps because solar covers part of the load: expected, not a bug. Build 300's whole-house load (consumption / voltage) was dropped on purpose (301). Cable = `sensor.tesla_wall_connector_tuya_meter_temperature`.
  - Chart: grid blue and cable red (Energy colours), cable drawn smooth (whole-degree sensor), each peak at >= 3/4 of the height (top = peak / 0.75 rounded down), grey dotted "63 A fuse limit" / "70 °C cable limit" lines only when inside the scale (glow on the fuse label if a curve crosses it), axis figures glow like Energy (also on the Charge Curve).
  - Tiles: Peak Grid Amps (with time) / Peak Cable Temp; Charge Curve tiles renamed Peak Charge Amps / Peak Battery Temp; tile labels keep a gap before the next icon. Per-build detail: CHANGELOG.md. All untested on device beyond Ridhuan's screenshots.
- 307: Charge session graphs read together. Tap and hold on Charge Curve or Home Load shows the white line, dots and a Solar-style box (summary time, icon over value: battery %, amps, battery temp / grid amps, cable temp) on BOTH graphs at the same moment (`ChartHold.swift`: one shared hold time, `ChartReadingBox`). A graph with no reading at that time (outside its range) shows nothing. The box replaces the legend in a 62 pt space above each graph (replaces the one-line text readout). Why: Ridhuan wanted the Energy/Solar look and to compare car and home at one moment. Untested on device (box position above the graph may need tuning).
- 308: Charge session graph spacing and hold box. The space between the peak tiles and the top of the Charge Curve and Home Load graphs shrank from 62 pt to 26 pt (legend row height in `ChargeCurveChart` and `HomeLoadChart`). The tap-and-hold box (`ChartReadingBox`, `ChartHold.swift`) is now a one-line pill: time, divider, then icon and value per reading, instead of a tall icon-over-value card. Why: Ridhuan found the gap too big and the box clumsy. Legends renamed: SoC %, Charge amps A, Grid amps A, Cable temp °C; Home Load right label shows grid amps only. Mockups: mockups/hold_box_build308.png, legend_labels_build308.png. Untested on device.
- 309: Grid Current prefetch. At app open and return to front, `GridPeakSync.prefetch()` reads the peak grid amps for today, this week, this month and this year (HA statistics, cached in `GridPeakSync` memory, finished periods saved as before) after the daily-peak sync. `GridCurrentSection.load()` shows a cached value at once (`GridPeakSync.cached`) instead of "Reading from Home Assistant…". The statistics read moved from the view into `GridPeakSync.statistics`. Why: Ridhuan waited on the Energy page for Grid Current. Past weeks/months/years still read on first view (then saved). Untested on device.
- 309 (all pages): app open / return to front also runs `TyreLog.refresh` (Tessie tyre history, own 15 min throttle) and `RecentPlaces.sync`, so Tyre and Location pages open ready. Audit result: Energy/Impact (`EnergyStore.refresh`), Home (`HomeModel`/`MyHomeModel`), charge sessions curves/home load, vehicle history, electricity share, Grid Current already synced at open. Still read on demand by design: charger search (depends on map position), route/climb/drive lookups, past periods.
- 304: `sensor.teslar_electricity` v2 adds `months` (finished months since Sep 2026: days + BillUse sums, `EnergyStore.shareMonths`). Reason: Fleetly only has hourly HA data for days older than 9 days, so its Nov 2026 car share differed (RM 307.83 vs 307.02). Fleetly uses these for closed months.
- 304 (later): sensor v3 also posts `cost` (`shareCosts`, Charge Cost page values per month). Fleetly now takes the home cost straight from it (Ridhuan: just bring the value from Teslar to Fleetly).
- 304 (sessions): `sensor.teslar_sessions` posts sessions since 15 Aug 2026 ([start, end, home, wall kWh, paid]) for Fleetly.

## Build 310
- Grid current card: label under the bar now reads "N% of Main DB fuse limit" (was "N% of Main DB") to make clear the percentage is against the main fuse rating (GridLimit.mainDB).
- Text-only change in GridCurrent.swift; no data or backup format impact.

## Build 311: Trip Calculator (4th page, after Simulation; design "E", Tesla Energy style)
- `TripPage.swift` (pager id 3, 4 page dots), maths in `TripMath` (Core/ChargeMath.swift, checked in Tools/SelfCheck). Mockups: mockups/trip_calculator_E_v2.png (picked) and earlier A-F.
- Question: how fast can the Tesla go on a round trip and still cost no more than the Civic's petrol (max Wh/km and cruising speed).
- Maths (Ridhuan's formula, verified): budget = km / km-per-L x price; home recharge (leave 100%, arrive SoC_end, back to 100%) paid first; the rest buys DC energy; w_max = kWh x 1000 / km. Short trips (home recharge costs more than the petrol): energy = budget / home rate x home eff, so w_max = home break-even (flat up to ~210 km with defaults), then falls towards the DC break-even. Separate home and DC efficiencies.
- Speed: least-squares fit Wh/km = a + b x speed^2 over up to 10 samples (Energy consumption page, `trip.samples`); hidden if fewer than 2 usable samples, b <= 0, or w_max <= a.
- UI: title/subtitle/switch copied from Simulation (PageTitle, left), rows fade under the switch when scrolled. Consumption / Speed switch, big number, edge-to-edge bars for 100-1500 km (tap/drag picks a distance), blue drag slider 10-1500 km, "Pick on map" (start = Tessie home zone else car; tap or search destination; Apple Maps driving distance x 2), Cost Comparison thin bars, Settings rows -> Petrol car / EV charging / Battery / Energy consumption pages.
- Defaults: RM1.99/L, 11 km/L (slider 8-20), home RM0.55, DC RM0.99, home eff 90% (85-95), DC 95% (90-100), arrive 20%. Usable battery = Tessie capacity (80.4 fallback) x 95.5%.
- Settings use the `trip.` prefix (in backups).
- 312: the bars and the distance slider move only after a 0.5 s hold (`holdToDrag` in TripPage.swift: LongPress 0.5 s then drag, light haptic, slight brighten). Why: Ridhuan found them too sensitive; a scroll or brush changed the distance. Also icons on the Settings rows (fuelpump, ev.charger, battery.100percent, gauge), like other settings lists. Untested on device.
- 313: swiping left/right on the bars or the distance slider changes tab again (hold gesture is now simultaneous; once armed after 0.5 s, `HoldLock.shared` disables the pager and page scroll). EV charging icon `bolt.car` (ev.charger looked like the fuel pump). Dotted blue line = DC break-even Wh/km (the long-trip limit), labelled right under the line on the graph with a glow (`chartLabelGlow` + soft blue shadow, 0.45 / r3 since 314), tappable with an (i) that opens an InfoSheet explaining it with the live numbers; no legend row.
- 314: swipe-to-tab still failed on device in 313 (a SwiftUI LongPress+Drag, even as `simultaneousGesture`, blocks the pager's sideways pan). The hold now uses the app's `holdToRead(after: 0.5)` (SidewaysSwipe.swift, UIKit long press on iOS 18, same as the Energy/charge graphs), which lets swipes through. Caption ROUND TRIP renamed TRIP DISTANCE (also the map sheet title). Pick on map takes up to 10 stops (tap or search), legs Home -> 1 -> 2 ... by Apple Maps in the order added, plus Return home (switch, default on); total = trip distance. "Leave home with" (EV charging page, `trip.startSocPct`, default 100%): home recharge in the cost maths is now (leave - arrive) x usable. Charging plan (`TripMath.plan`, `TripPlanPage`, row under Cost Comparison): leave at that %, drive at the max Wh/km, never below `trip.reservePct` (20%); each stop charges only what the rest needs, up to `trip.maxChargePct` (90%, default chosen because 80% gave a 2nd tiny stop on 530 km); times from `PublicMath` at `pub.speed`. Untested on device.

## Build 315: map sheet search field stays visible
- Problem: on the Trip distance (multi-stop map) sheet, tapping "Search a stop, or tap the map" raised the keyboard, which squeezed the VStack (map min height 260 + stop list up to 300 + button) and pushed the search field off the top, so Ridhuan couldn't see what he typed.
- Fix: `.ignoresSafeArea(.keyboard, edges: .bottom)` on the sheet's VStack in `TripMapSheet` (TripPage.swift). The keyboard now covers the map and stop list; the field and results list stay at the top. Layout otherwise unchanged.
- Untested on device.
- Also in 315: removed the "Before the trip" section (Leave home with) from the EV charging page; the same setting (`trip.startSocPct`) stays on the Charging plan page.
- Also in 315: Charging plan row "Lowest battery between charges" renamed "Arrive at DC charger" (it was truncated; same setting `trip.reservePct`).
- Also in 315: the Charging plan Route line shows the map destinations between the charging stops, in km order. `TripMapSheet.onUse` now also returns each stop's km from home; stored as `trip.destinations` ("name|km;...") with `trip.destDistanceKm`, shown only while the trip distance still equals that value (changing the distance with bars/slider hides them).
- Also in 315: charging stop detail is one line ("+46.1 kWh · about 25 min"); the charger kW is set in Simulation › Public charging.

## Build 316: search spacing and reserve row title
- Trip distance map sheet: the search field now has 20 pt above it (was 8), so it no longer touches the title/Cancel row when the keyboard is open.
- Charging plan: row "Arrive at DC charger" renamed "Lowest battery". The setting (`trip.reservePct`) is the minimum battery at every DC charger and when arriving home, so the old title was wrong.
- Untested on device.
- Also in 316: charging stop detail kept on one line: "+51.2 kWh · 28 min" ("about" dropped, single line with slight shrink allowed).
- Also in 316: grey notes (`TFootnote`) on the Trip pages no longer get an extra 20 pt side padding, so they line up with the row titles (58 pt) like on the Menu pages. Mockup: mockups/footnote_alignment_316.png.

## Build 317: map page redesign (TripMapSheet)
- Problem: with the keyboard open the search field slid up under the title row and the address results sat above the map (build 315/316 spacing tweaks didn't fix the layout).
- Now: the map fills the page; search field floats at the top with results as a dropdown card under it; Home / stops / Return home / Total / "Use N km" live in a card at the bottom. `.ignoresSafeArea(.keyboard)` is on the map so the keyboard just covers the bottom card and nothing moves. Mockup: mockups/map_page_redesign_317.png.
- Untested on device (CI is the only compiler); watch for the bottom card overlapping the Apple Maps logo and the dropdown height.

## Build 318: Charging plan arrives home at the Battery page value
- Problem: the Route line's "Arrive home" always showed the "Lowest battery" value (15%) while the cost calculation uses Battery › "Arrive home with" (`trip.endSocPct`, 20%). Two separate settings, shown inconsistently.
- `TripMath.plan` now takes `endSoc` (default = reserve): the last leg is planned to reach home at that %, and the final charge stop adds just enough for it. Charging plan passes `trip.endSocPct`.
- Row "Lowest battery" renamed "Arrive at DC charger" (`trip.reservePct`, it only sets the battery at charger stops). Arrive home in the Route line has the note "set in Battery › Arrive home with".
- Arrive home is set only in the Battery page; the Charging plan page does not have its own setting.
- Untested on device (CI is the only compiler); SelfCheck has a new case (reserve 15, home 20).
- Also in 318: the Route caption shows "Kilometer mode" (distance set with the bar/slider, no map destinations) or "Destination mode" (map destinations in the route).

## Builds 319-320: Charge Calculator rename, battery bar touch
- The third page's title is now "Charge Calculator" (was "Simulation") and its subtitle "When to start charging, and what it costs" (41 chars, same length as the Trip Calculator one, fits one line). The Home/Public charging switch and the code names (SimulationPage, SimulateView) are unchanged.
- A combined "Plan" tab (Simulation + Trip behind one switch) was mocked up and dropped by Ridhuan; the four pages stay as they are.
- Build 320: on the battery bar (TBatteryBar) only the white limit handle takes touch (hold 0.5 s, then drag to set the limit); the rest of the bar passes touches through so swiping over it changes the page.

## Build 321: Trip Calculator revamp (route-based, two modes, real chargers)
- Distance slider and bars removed; the trip is always a map route (`TripRoute.swift`: stops, return home, thinned points, saved in `trip-route.json`, not in backups). Destination card under the switch is one line ("A › B › Home") with Change.
- Switch "My driving" / "Petrol match" (`trip.planMode`; the old Consumption/Speed toggle is gone, both numbers show side by side). My driving: `RecentPlaces.whPerKm` (else rated range) + hills, cost with the real stops vs petrol. Petrol match: `TripMath.calculate` average Wh/km; speed from the flat part (hills take their share first).
- Both modes use Navigate's logic: `Elevation.climb`, `ChargePlanner` (Open Charge Map). Planner now takes reserve and charge-up-to; chargers get one entry per pass so an out-and-back route can use them twice (`RouteCharger.id` includes `along`).
- Charging plan lists real charger names, kW, km off the route; tap opens Maps. Old `TripMath.plan` stays (SelfCheck) but is unused by the app.
- Not done: recent destinations list, elevation graph (hills shown as numbers). Untested on device; CI is the only compiler.

## Build 322: Trip Calculator redesign (option B, calmer)
- Page is now: destination card, cost bars (Petrol grey vs Tesla green home / blue DC, RM labels), route strip (hills as a grey shape from the Open-Meteo profile, numbered charging stops on it, one grey line "132 Wh/km · 79 km/h · hills +3.0 kWh"), Charging plan row, one Settings row. Why: Ridhuan found build 321 too busy; mockup mockups/trip_calculator_chart_322.png (B).
- Petrol match shows the Wh/km and km/h numbers on top of the same bars (equal height by design) with the DC break-even line.
- Settings row opens `TripSettingsPage`: Petrol car, EV charging, Battery, Energy consumption (speed samples).
- `Elevation.Climb` gained `profile` (heights along the route, cached; old cache entries without it are re-read). Untested on device.

## Build 323: Trip Calculator Tesla-style bars and battery graph
- Page order: destination row (flat, hairline), [Petrol match only: max Wh/km and km/h side by side], cost bars, battery graph, three figures, Charging plan row, Settings row. Mockup: mockups/trip_calculator_tesla_style_323.png. Why: build 322 looked empty; Ridhuan wanted the bars kept with labels inside, a graph with the SoC, and a more Tesla look.
- Cost bars: muted shapes (petrol dark grey with RM, litres; Tesla segments "DC RMx" / "Home RMx" with a thin coloured top edge). My driving shows a down arrow with the saving above the Tesla bar (up arrow, orange, if dearer). No label under the Tesla bar.
- Battery graph (128 pt): SoC from home through each charging stop and back (stops = numbered rings), hills from the Open-Meteo profile using the full graph height, dotted 20/50/100% lines.
- Figures: Total time, Charging time, and Consumption (My driving, Wh/km incl. hills) or DC break-even (Petrol match, tap for the explanation).
- Petrol efficiency is now per mode: `trip.drivingKmL` (default 16, My driving) and `trip.petrolKmL` (11, Petrol match); price shared. Both on the Petrol car page. Untested on device.

## Build 325: smoother stop reordering
- Reordering stops on the trip map no longer blanks the distances: rows animate into place, old distances stay until the new legs are all calculated (`recalc()`), then swap in at once.
- Why: dragging a stop used to clear all leg distances and refetch them one by one, so rows flickered. Only the order and the recalculation timing changed; distances, route and charging plan logic are unchanged.
- Trip Calculator state after 321-325: two modes (My driving / Petrol match), map-only multi-stop destination, real charger names in the plan, altitude-shaped battery graph with destination (orange) and charging (white) markers, per-mode petrol km/L, "Arrive home with" in Charging plan settings. Not yet verified on device: Build 325 reorder smoothness.

## Build 324: battery graph follows the road
- The SoC curve was a straight line between stops. Now each leg (home, chargers, arrival) is shaped by the Open-Meteo elevation profile: flat Wh/km per km plus climb energy per rise (65% of a descent recovered, same formula as `Elevation.extraKWh`), scaled so the leg still ends at the plan's arrival/leave % (`TripPage.socPoints`). Steeper climbs drop faster, descents flatten or rise. Without a profile it stays a straight line. Why: Ridhuan expected the curve to reflect altitude. The elevation profile is 100 points spread evenly by index, so the shape is approximate. Untested on device.
- Also in 324: Trip distance map sheet: stops are reordered by dragging the three-bar handle on each row (44 pt per step, legs recalculated; order = driving order); the Return home switch is no longer clipped at the right edge (fixed size and 4 pt side padding). Untested on device.
- Also in 324: "Arrive home with" moved from the Battery page to the Charging plan page (under "Charge up to"); the Battery page now only shows the usable battery.
- Also in 324: the cost bar segment for public charging reads "Public RMxx" (was "DC RMxx").
- Also in 324: battery graph marks the destination stops (orange numbered dots on the curve, dashed line down, "Destination" or "Destination N" under the axis) next to the white charging-stop rings.


## Build 326: Charging plan options (thread "Add destination and low-SoC charging options")
- Two switches on the Charging plan page: "Charge at destinations" (`trip.destCharge`, charge up to `trip.destLeavePct` 100%, priced at `trip.destRate` RM0.99/kWh with home efficiency; counted with the public cost) and "Fast charging only" (`trip.fastOnly`).
- `ChargePlanner.planTrip`: with destinations the route is planned leg by leg between map destinations, the battery restarts at the destination level (`ChargePlan.destinations`). Fast mode tries every "charge up to" from 50% to the setting and keeps the plan with the least total time (short charges stay on the fast part of the curve).
- Labels reworded: "Arrive at each charger with", "Charge each stop up to". Graph and Route list show the destination charge. Destination night time is not counted in total time.
- Why: Ridhuan wants shorter trips by charging at hotels and by charging only at low battery where power is highest. Mockup: mockups/charging_options_326.png. Untested on device.
- 327: tap and hold on the Trip Calculator's "Battery along the route" graph (`holdToRead`) shows a white line, a dot and the Charge Curve's pill (`ChartReadingBox`: km along the route, battery %) above the graph; the caption hides while holding. Untested on device.
- 327 (hold): the battery graph box appears after a 0.5 s hold (`holdToRead(after: 0.5)`), like the trip bars did.
- 327 (map): Trip Calculator has a "Route map" row under Charging plan (`TripRouteMapPage`): whole route line, home, destinations (orange pins) and numbered charging stops (white), fitted to the route. Untested on device.

## Builds 328-329: battery graph edge to edge, charging at destinations marked
- The Trip Calculator battery graph now runs the full screen width (caption keeps its 24 pt inset). Every charge is a white numbered ring in driving order (destination charges and road stops together); a destination with a charge shows the ring on the curve plus its dashed line and label, instead of the orange dot. Why: Ridhuan wanted to see charging also happens at destinations. Mockup: mockups/graph_edge_destinations_328.png. Untested on device.
- 329: per-destination charger toggle on the Trip distance map rows (bolt button, `TripRouteData.Stop.charger`, nil = yes). With Charge at destinations on and the toggle off, the plan charges at the nearest DC charger within 25 km along the route (`DestCharge.nearby`): shown in Charging plan Route right after the destination, its time is NOT added to travel/charging time, its energy is priced at the public rate. No such charger = no charge there. Untested on device.
- 330: Trip distance map sheet: the (-) button is gone; swipe a stop row left to reveal a red Delete box (custom drag, rows are not in a List), press it to delete. Works for a single stop too. Untested on device.
- 331: fix for 330 (compiler could not type-check the stop row): row built in `destinationRow` helper.
- 332: Trip Calculator destination row has a red "Reset" next to "Change" (confirmation "Remove this route?"): deletes the saved route (`TripRouteData.clear`) only. Charging plan options, petrol, rates, battery and samples are kept. Untested on device.
- 333: charge numbers are consistent: `ChargePlan.numbering` numbers every charge (destination charges and road stops) 1, 2, 3 in driving order; the graph rings, the Charging plan Route list (numbered dots, "Charge N there") and the Route map markers all use it. The map now also marks charging at destinations (at the nearby charger, or at the destination). Untested on device.

## Build 334: Trip Calculator redesign (option A)
- Destination is now a card: route as Home → stops → Home (long routes show "+ n more"), km and stop count, a blue "Edit route" button and a red "Reset". With no route it is one big blue "Where to?" button (`destinationCard`, `tripBlue` #3E6AE1).
- The cost is now one big "RM145" (Tesla total) with a green/orange "RMx cheaper/more than petrol" pill, petrol RM and litres below, and a thin Home/Public split bar with legend (`costBars`). The two-bar chart was removed. Petrol match mode keeps its hero above and shows no saving pill.
- Why: Ridhuan wanted the destination button and the final cost more obvious, in a Tesla style (ideas from ABRP/Google Maps). Mockup: mockups/trip_calculator_redesign_options.png (A). Untested on device.
- 335: fix for 334: the scroll content now starts 24 pt lower, so the destination card / "Where to?" button is not shaded by the top fade when the page is at rest. Any new top card on this page needs the same offset.

## Build 336: Trip cost (Town side of the Trip Calculator, thread "Add Trip cost page (Tesla vs Mazda)")
- `TripCostPage.swift` (`TripCostBody`): after Ridhuan's choice (mockups/trip_town_travel_options_337.png) it is not a 5th page. The Trip Calculator header switch is now Town / Travel (`trip.view`, default Travel); Town shows this body, Travel the existing route page, whose My driving / Petrol match switch moved to a "Cost figures > Based on" menu row. Compares a city trip in the Tesla Model 3 with the wife's Mazda CX-3. Maths in `TripCostMath` (Core/ChargeMath.swift, checked in SelfCheck against the 20 km example: RM2.54 solar, RM2.79 night, RM4.98 Mazda).
- Formulas: wall kWh/km = Wh/km / 0.90 / 1000; solar kWh = energy+capacity+network = 41.83 sen; night grid kWh = solar + AFA + SST x (solar+AFA) + KWTBB x solar = 49.74 sen; upkeep RM0.062/km (tyres RM2,600/50,000 km + alignment RM100/10,000 km); Mazda = km / km-per-L x RM1.99 (BUDI95). Servicing excluded.
- Why solar is not free: exported kWh are netted against import at energy+capacity+network, so charging from solar gives that credit up.
- Rates are NOT set here: solar kWh = `Tariff.rates().exportOff`, night grid kWh = `.importOff` (the app's own electricity settings, AFA per month), shown read-only on Solar and night charging. Own tariff page was removed (Ridhuan: redundant). If no AFA is recorded the night rate is lower than 49.74 sen.
- Settings (Settings row at the bottom of Town, groups open sub-pages): Energy (solar/night), Vehicles (Tesla, Mazda), Calculator (slider defaults/ranges, explainer). Keys use `trip.cost.` (inside the `trip.` backup prefix, so backed up; nothing private).
- Assumptions that change (editable): AFA, petrol price (unsubsidised about RM3.40/L), off-peak energy rate (peak 28.52 sen weekdays 2-10 pm), import band 800-1,500 kWh, export below import.
- Later: use real Wh/km from Tessie or Home Assistant; blend solar and night by the real solar share (`trip.cost.solarSharePct` is stored, not used yet). Untested on device; CI is the only compiler.

- Town redesign (after Ridhuan's picks, mockups/trip_town_distance_options_337.png C): no Tesla/Mazda sliders; Tesla Wh/km (`trip.cost.whDefault`, Tesla page) and Mazda km/L (Mazda page) are plain settings. Distance is a big number over a native snapping ruler (`DistanceRuler`, 1 km per tick, range/default in Settings > Distance ruler). Tesla and Mazda cards are side by side; the winner's strip reads "Saves RMx · N% less" (N = saving / the dearer trip). Untested on device: the ruler is a horizontal scroll view inside the pager, so a swipe on the ruler scrolls the ruler, not the page.
- Town live status (build 336, last step): "Right now" card (Tessie battery %, charging kW from Wall Connector `myHome.carW`, else Tessie charger power), PLANNED DISTANCE, side-by-side cards, then the verdict card last. Solar/Night label for the Tesla card is automatic while charging: solar share = (solar W - house load) / car W, Solar if >= 50%, else Night; a tap on the toggle overrides. Verdict: "Drive the Tesla" unless the battery after the trip would be under 15% ("Take the Mazda") or the Mazda is cheaper; it speaks in battery %, using usable = Tessie capacity x 95.5% and Wh/km at the battery. Mazda service cost: Settings > Mazda CX-3 > Service cost (RM/km, `trip.cost.mazdaServiceRMkm`, 0 = card shows Excluded, otherwise added to the Mazda total). Untested on device.
- 340: Town distance ruler snapped to the left edge (padding around the ticks, viewAligned snaps to the leading edge). Now `.contentMargins(.horizontal, (width - tick) / 2, for: .scrollContent)` so ticks snap to the centre line. Found from Ridhuan's screen recording description; untested on device.
- 341: Town "Right now" showed Tessie's stale "Charging 2.0 kW" while My Home (Wall Connector via Home Assistant) showed 0 kW. Charging kW and plugged-in now come from `myHome.carW` / `myHome.connected` (same live source as My Home); Tessie is only the fallback when Home Assistant has no car power. Untested on device.
- 342: Town page answers "stop charging and drive the Tesla, or take the Mazda?" (Ridhuan's goal for the page). No Solar/Night toggle any more: two side-by-side option cards ("Drive the Tesla: stop charging now, finish tonight" priced at the night grid rate, because that is when the stopped charge is finished; "Drive the Mazda: Tesla keeps charging"), BEST bubble under the cheaper one, verdict last. Rows: Energy / Night power / Service and Used / Petrol / Service. Verdict wording uses the live charging kW "for each hour you are out"; when the charge is on solar it adds the extra night cost = kW x (night rate - solar rate), i.e. AFA+SST+KWTBB on that energy (RM0.16 at 2.0 kW). Footnote gives the solar-recharge total. Untested on device.
- 343: Town has a blue MAP bubble beside PLANNED DISTANCE that opens the same `TripMapSheet`. Town keeps its OWN route (`town-route.json` in Application Support, not in backups; Travel keeps `trip-route.json`). "Use" sets the planned distance to the route total and shows "Home > stops > Home" under the number while the distance still equals the route; dragging the ruler goes back to a manual distance. The ruler range stretches to the route km if it is above the setting. Verdict last sentence now "You still save N% (RMx) compared with the Mazda for your planned trip." and the grey pricing footnote moved into an (i) beside "YOUR OPTIONS FOR THIS TRIP" (InfoSheet). Untested on device.
- 344: Town ruler no longer jumps ~50px down when a route is picked. The grey "Home > stops > Home" line under the distance number is always laid out (a blank line when there is no route), so the ruler and everything below keep the same height. Untested on device.

## Build 345: charge limit slider like the Tesla app (thread "Copy Tesla charge limit slider")
- My Car charging box (`CarPage.chargingPanel`): the % bubble above the thumb is gone (the finger hid it). The fixed "Charge limit: 83% · state" line above the slider is always shown (the "Slide to set the limit" text is gone).
- Press and hold the thumb area 0.5 s: medium haptic, thumb grows, grey tick lines fade in at 50, 55 ... 95 %. While sliding, each 1 % change gives a light selection haptic. Ticks fade out on release.
- Why: Ridhuan could not see which % he was at while sliding. Untested on device.
- 346: Town route line has equal spacing above (to the km number) and below (to the ruler labels), and scrolls right to left in a loop when it is too long to fit (`MarqueeText`, fades at the edges; still when it fits). Untested on device.
- 347: Fix for 346: the scrolling route line (`MarqueeText`) made the whole Town page wider than the screen because its long text took part in layout. The text is now measured in a background and drawn in a clipped overlay, so the line is always exactly the page width. Untested on device.
- 349: Tesla Model 3 settings page (`CostTeslaPage`) revamped to mockup A (mockups/trip_vehicle_settings_revamp.png). Top card shows live upkeep RM/km with a tyres-vs-alignment bar; rows grouped into rounded cards Consumption / Tyres / Alignment; Consumption has − / + buttons beside the Wh/km field; the long footnote is gone (the live result replaces it). Mazda CX-3 page got the same treatment (RM per km petrol + service card; helpers `TCostHero/TCostCard/TCostLine` shared). On Town, tapping the Tesla or Mazda option card opens its settings page. Same keys and values as before, so backups are unaffected. Untested on device.

## Build 350: settings page layout and thousands commas
- Tesla/Mazda settings: the "Consumption" label is no longer cut off (narrower stepper value field `TValueField(width:)`, tighter −/+ spacing, title has layout priority), and the − button now sits next to the value.
- `TValueField` shows commas (grouping on, en_US) and puts "RM" in front of the number (RM2,600). Values are still stored as plain numbers, so backups are unaffected.
- Commas also added to `rm0` (Trip), `CarModel.kmText`, Location km text, battery history max km, `ChargeMath.rm`. Use `Num.whole` / `Num.en` for any new number display.
- Trip Calculator subtitle is "Your trip cost against the petrol car" for both Town and Travel.
- Why: Ridhuan's screenshot showed 2600 RM, 50000 km and a truncated label. Untested on device.

## Build 348: AFA fetched monthly
- `AFAFeed.swift`: at app open / return to front (max every 6 h) reads the public Suruhanjaya Tenaga page st.gov.my/AFA (no API; the chart data is a JS list `{ month, year, rate }` in RM/kWh) and records the AFA in `tariff.afa` (sen). Solar kWh / Night grid kWh and every bill maths already follow `Tariff.afa`, so they update by themselves.
- Never overwrites a month already recorded by hand or from a bill; only months the feed filled (`tariff.afaAuto`) are refreshed. Typing a rate removes the auto mark. Rate row shows "AFA from Suruhanjaya Tenaga".
- Fails quietly (offline, page layout changed): the latest recorded AFA keeps being used, as before. If it stops working, the regex in `AFAFeed.parse` is the place to look.
- Why: Ridhuan wanted the kWh costs to change every month without entering the AFA. Untested on device.

## Build 351: Energy Value chart matches Tesla
- `ValueBarsView` (ImpactValue.swift): year bars are thin (about 15% of the slot, max 4.5 pt) like Tesla; the peak RM label sits close to its line (spacing 2).
- Month labels are Jan Feb Mar (abbreviated) instead of J F M, 10 pt, one per slot.
- Months with no value yet show a dim green dot and a dim label instead of nothing. Applies to charts of 12 bars or fewer (also zero days in a week).
- Why: Ridhuan compared with the Tesla app screenshot. Untested on device.

## Build 352: Energy Value week and month views
- Week labels are Sun Mon Tue (abbreviated) instead of S M T.
- Month view (days, 15–31 bars) shows a small dim green dot for days with no value yet, like the year view; bars stay thin.
- Why: Ridhuan asked for the build 351 look on Week and Month too. Untested on device.

## Build 353: charge limit slider, hold the circle (thread "Copy Tesla charge limit slider")
- Why: in 345 the hold area was the whole track and the limit jumped to the finger, so a hold anywhere changed it. Now only the white circle (44 pt hit area) takes the touch; hold 0.5 s (medium haptic), then the drag is relative to where the finger grabbed it (no jump). Swipes and taps elsewhere do nothing (`CarPage.chargingPanel`).
- Ticks now every 10% (50-90) as in the Home Assistant car card: thin grey to 70%, thicker and whiter at 80 and 90; drawn above the green fill.
- Slots: within 2% of each 10% the circle drops in and stays, with a rigid haptic; elsewhere a light tick per 1%. Untested on device.

## Build 354: Friday and Saturday schedule parked at 10am (Home Assistant only, no app change)
- Problem: the car showed a 6:00 start on Fri/Sat mornings, charged about 13 s, then the live "Tesla Charging - Controller" stopped it (no-charge nights until 7am). Source: `volttime_rearm` parks the schedule at ready time minus buffer (live values 06:00 and 0 min) on every unplug, and no night plan runs Thu/Fri evenings to move it.
- Now `volttime_rearm` writes 10:00 when the next ready time falls on a Fri or Sat. Ridhuan picked 10am because Excess Solar has normally started by then.
- Tesla starts at once when plugged in with the next start more than 18 hours away and not the same day (owner's manual). So on Thu/Fri the ready time stays until 18:00 (arriving 14:00: 06:00 is 16 h away, 10:00 would be 20 h). A second trigger at 18:00 on Thu/Fri (not in Fast mode, not during a Trip charge), or any unplug after 18:00, then writes 10:00. Saturday goes back to the ready time for Sunday.
- Cloudy morning (read from the live automations, not observed): Solar Excess drops the car to 5 A within a minute and stops it after about 3-4 min.
- Applied to live HA on 2 Jan 2027, backup `volttime.yaml.bak-20270102` in the HA config root. First real run: Thu 7 Jan 2027, 18:00.
- Live HA also has automations that are not in this repo (`automations.yaml`: Controller, Solar Excess, "ready by 6am (Saturday 7pm reset)", which puts the ready time back to 06:00 every Saturday 19:00).

## Build 355: power under 1 kW shown in watts
- My Home flow labels (Solar, Home, Grid, car), the My Car home-meter line and the Charge page "Power" row now show whole watts below 1 kW ("450 W", idle "0 W") and one-decimal kW from 1 kW ("1.3 kW"). Switch point and idle format were not checked against the HA Tesla Energy page (no HA access from the cloud). Solar shows "Idle" only when it is 0 W (night).
- One helper: `MyHomeModel.power(_:)` in MyHomeView.swift; `kw(_:)` is still the number-only version.

## Build 356: no "Charge complete" under the battery line
- When charging is complete, the line under the battery % on My Car (and the car detail page) now shows the usual status (Awake / Asleep etc. with place) instead of "Charge complete".
- "Complete" stays in the charge limit box, where Ridhuan wants it.
