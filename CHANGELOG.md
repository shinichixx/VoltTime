# Changelog

Older history: `docs/TESLAR.md` section 8 (kept there because Menu › Documentation shows it in the app). Read only when needed.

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
