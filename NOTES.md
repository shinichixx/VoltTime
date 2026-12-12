# VoltTime / Teslar notes

- Sideloaded unsigned IPA. CI is the only compiler. Every change bumps CURRENT_PROJECT_VERSION in project.yml.
- File pickers: copy-mode UIDocumentPickerViewController via FilePicker.swift (asCopy: true).
- My Home scene photos: Sources/Photos/home_sky{sky}_{1..4}.heic. _3 is the whole scene, _1/2/4 are garage patches (400x480) drawn at HomeSky.patchOrigin (240, 850); 1 charging, 2 plugged, 4 home unplugged.
- My Car photos: Sources/CarArt/car_*.jpg (studio photos, background already the page colour).

## Build 289: brighter car at night
Ridhuan wanted the car clearly visible at night like the official Tesla app. In the night My Home scene the car sits in a dim garage patch. The night patches (home_sky0_1/2/4.heic) were re-encoded with the car region lifted (darker pixels gain more, soft feathered mask, rest of the scene untouched). Pure asset change, no Swift change. Tune by re-running the lift on the original patches if it needs to be brighter.
