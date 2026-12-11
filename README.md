# VoltTime

**Full documentation (connections, data fetched, storage, build history): [docs/TESLAR.md](docs/TESLAR.md)** – updated with every build.

iPhone app for Ultra Rouge (Tesla Model 3 LR RWD) charging, built from
[tesla-home-charge-planner](https://github.com/shinichixx/tesla-home-charge-planner) and
[Tesla-M3-Charger-Calculator](https://github.com/shinichixx/Tesla-M3-Charger-Calculator).

Dark, Tesla-app style. Three pages, swiped left and right (no tab bar):

Power saving (build 253): Home Assistant values come over one live link (websocket `subscribe_entities`, closed
after a minute unused and in the background), falling back to plain requests only when it is down; one refresh
loop per source, only for the page in front; retries wait 5 / 15 / 30 / 60 s while a server can't be reached;
drawn animations at 60 fps (rain 120) and resting while hidden; Tessie /battery and /location only when needed;
S3XY Commander listens hard only for a minute after opening, a Wi-Fi change, or on the Battery page.

- **My Home** – the "Home IM2 Kuantan" page (was the Tesla dashboard in Home Assistant): scenario photo with live
  Model 3 / Solar / Home / Grid power with animated pulses along the wires (direction = power flow, green = solar,
  yellow = grid, one speed rule for every line and for My Car,
  12 kW = 112 pt/s, half pace below 0.5 kW; solid green cable on DC fast charging), Exporting / Importing / Self-powered, and three rows:
  - Tap the **Model 3** figure – charging current slider (5–32 A) and Start / Stop charging, sent straight to the car.
  - **Energy** – opens on **All** (solar, home, Model 3 and grid lines together, with six numbers below). Tesla-style: Day / Week / Month / Year / Lifetime menu, Choose Date (Day / Month / Year / Custom up to 31 days), Home / Solar / Vehicle / Grid bar at the bottom,
    stacked areas for a day (tap and hold to scrub), bars for longer periods (All: one bar each, supply above 0, usage and export below; grid import light grey, export dark grey in every view), Energy Flow rows. The eye shows one total in the view's colour, fading to black at 0. Day graphs use
    5, 10, 15, 30-minute or 1-hour steps (My Home › Settings › Energy Graph; older days 15-minute or hourly). Curves come from the same shared store as Impact.
  - **Utility Bill** (All, Home, Vehicle and Grid views; Home and Vehicle show their share by grid energy used, All adds the savings from solar, and the Solar view shows each saving in Energy Flow) – TNB Domestic ToU / NEM 3.0 bill worked out like the real one, with the AFA
    and threshold of each month and public holidays off-peak. Day / Week are shares of the month's bill (estimates),
    Month shows so far and the full-month estimate, Year / Lifetime add the monthly bills. The eye shows the breakdown.
  - **My Car › Charging** – Charge History shows each session's cost (home: the month's home cost shared by kWh
    from the wall); the running month counts the solar instalment day by day. Tap a session for its page
    (build 254): start / end battery %, duration, average power, and for home sessions Used (Tuya meter power
    between the exact power-on and power-off, read once from Home Assistant while it still keeps the readings,
    else its 5-minute / hourly energy), Added (battery % gained × Tessie capacity × 95.5%), Efficiency and Loss,
    with an (i) explaining them, and the Charge Level graph with wall power.
  - **My Car › Charging › Charge Cost › Total** shows the month's km driven (Tessie drives) and RM/km.
  - **Utility Bill Calibration** (My Home › Settings) – enter each TNB bill from September 2026; months with
    *Apply to future estimates* on correct estimates. Utility Bill: every
    view, Grid and Solar included, has an *App / TNB* (or *Calibrated*) switch.
  - **Impact** – Energy Value is the TNB bill without solar minus the bill with it (same maths as Utility Bill).
    Tesla-style cards for Day / Week / Month / Year / Lifetime: Self-Powered, Model 3 on solar (+ km on
    sunshine), CO₂ avoided (0.740 kg/kWh, Peninsular 2024) and Solar Forecast (follows the period: today's forecast with hourly actual bars and a Today / Tomorrow switch, a past day's forecast and
    actual bars, longer periods actual bars with forecast marks; touch and hold to read one). Energy is kept on the phone in one
    file (energy.plist: one curve per day, 5-minute, or hourly where Home Assistant no longer had more) shared with the
    Energy page. Home energy, vehicle history, charges and drives are read once, kept for good and backed up; each update reads
    only what came after the last successful one. Menu › Connection › Re-download History reads them again.
  - Energy and Impact always open on **Day / Today** from My Home. Tapping the house photo opens Energy too:
    car → Vehicle (only when the photo shows the car), solar roofs → Solar, windows → Home, grid wire → Grid.
  - **Settings** – *Utility Rate Plan* (Tesla-style Summary: schedules, buy / sell prices; Pricing › Edit opens Monthly AFA with Previous months; Rate Components is read-only)
    and *Vehicle Charging*: *Charging mode* (Off / Routine / Excess Solar / Fast, sets `input_select.tesla_charging_mode`;
    the HA "Tesla Charging – Controller" automation still does the work), *Charging start time* (Routine only:
    location tomorrow GPS 73% / TSET 63% / Others, ready time, start time) → *Charge details* (duration, energy,
    safety buffer, start %, cost, charger and battery parameters), and the Home Assistant connection
    (home Wi-Fi address first, Tailscale when it does not answer; Menu › Connection shows which one is in use).
  The 9 scenario photos are built in (`Sources/Photos`, JPEG at iPhone width, ~1 MB total).
- Parked and asleep, the running light on the My Car photo is out.
- In D / R / N the My Car photo moves at the phone's GPS speed (else Tessie's): wheels, road line, a trail following the
  road's perspective and a faint wake (one Metal shader; still at 0 km/h; resting when My Car is not in front).
- While driving, My Car’s *Charging* row shows the charger sites within 5 km of the vehicle, counted on the phone
  from a saved 25 km Open Charge Map area centred 10 km ahead (new area at 15 km from its centre or after 24 hours,
  at most one request a minute).
- **Ultra Rouge** (the car, straight from Tessie – not through Home Assistant) – two layouts, switched in
  Settings → Car → Layout:
  - *View 1* – script title, car photo pinned behind the page (dims to 18% as you scroll), 100-tick battery ring with a
    draggable charge limit (centre fades to the limit and its range), 6 customisable buttons, Temperature | Tyres
    (top-down car at real Model 3 proportions), Security | Battery health (10 cells, max range, capacity, cycles ≈
    lifetime energy ÷ capacity), location, odometer, version and release date.
  - *View 2* – list style like the rest of VoltTime: charging panel (limit slider, amps, start/stop, charge port),
    5 buttons, rows for Controls, Climate, Tyres, Battery, Security, Location, Charging plan and Odometer.
  Settings → Car: Tessie token (Keychain) and car, Layout, Car photo (your photo with the background lifted on the
  iPhone, edge fade, brightness, size, optional plate blur; included in iCloud backups), Quick controls (every Tessie
  command that makes sense as a button, ask-first per button), Autogate (one RF pulse on
  `switch.porch_rf_controller_switch_1` through Home Assistant).
- **Simulation** – *Home charging* (when to start for any % by any time) and *Public charging* (Supercharger / DC
  time and cost). Nothing is sent to the car or Home Assistant.

**My Car › Location** is a full-screen map (as in the Tesla app) with a pull-up sheet: Navigate search,
Recents (where past drives ended, from Tessie, kept on the phone) and Charging (also opened from My Car › Charging › Chargers Location; chargers within 5 km of the phone (up to 50 km as the map is zoomed out), DC / AC filter, pins show zap + DC count and plug + AC count, site window headed by the operator, from Open Charge Map;
API key in Menu › Connection › Open Charge Map). Picking a charger turns its pin blue, zooms to it and opens its window (Navigate, Send to Car with time and distance); ✕ returns to the 5 km view. Move the map and, 0.5 s after you stop, the sites within 5 km of its centre load (the Chargers button returns to the ones around you). Tapping a place (or Navigate) opens the trip page (route, time, arrival charge, Send to Car; Leave Now opens Schedule for a departure or arrival time); the pin box sends it
straight away. The top-right arrow opens Waze to the vehicle; tapping the vehicle copies its coordinates.
The arrival charge uses the car's average Wh/km from the last 90 days of Tessie drives (rated range until there is 100 km of history) plus the hills from Open-Meteo (elevation data: Open-Meteo.com, CC BY 4.0).
If the arrival would be below the target (Set Arrival Energy, 10% by default), DC CCS2 charging stops from Open Charge Map
are added, timed with the Public charging curve plus 2 minutes each; Send Charger to Car sends the first stop.

**My Car › Tyres** shows each pressure beside its wheel over a bottom window (Highest / Lowest / Difference); swipe it up for the last air top-up (a cold reading 0.2 bar
or more above the previous one, from Tessie's tyre history, or your own entry), the last low and very low readings,
the editable colour ranges and the unit.

**My Car › Security** shows the car from above with each door, trunk and the lock on it, Sentry / Valet / Guest /
Keyless below the fold, and Flash / Honk / Boombox pinned at the bottom.

`homeassistant/volttime.yaml` is the Home Assistant package: at 7pm it quietly plans the night; it asks "Where are you
going tomorrow?" (Time Sensitive, GPS / TSET work from the lock screen) at the reminder times set in VoltTime
(Charge details → Reminders) only while the car is plugged in at home and unanswered, and when you plug in after 7pm;
sets the limit and writes a one-time Tesla charge schedule through Tessie. When VoltTime is open on an unanswered
charging night it shows the same question as a centre card.

Every push to `main` builds an unsigned `VoltTime_buildN.ipa` and attaches it to a GitHub Release (bump
`CURRENT_PROJECT_VERSION` in `project.yml` for a new build number).
