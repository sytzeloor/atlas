# Atlas

A globe-first weather app for iPhone and iPad, in a calm printed-atlas style. Free, no accounts, no API keys.

Atlas opens on the whole globe and flies in to where you are. Picking another place far away rises up over the globe, turns, and comes down on it. The globe is drawn in shaded relief: mountains lit from the north-west and seas that deepen in colour. The weather right now shows as small chips on the map: your own places in ink, the towns around them on paper, more and smaller ones the closer you zoom. Closer still (down to about 40 km each way) the map becomes Apple Maps, with roads, woods and villages, and the weather sits beside each town.

Spin the globe and switch between live clouds, rain, temperature and wind, each with a small key in the corner. Play back the last three hours of clouds, or the latest hours of satellite rain, and scrub through them. Pinch or double-tap to zoom in on any place; clouds and rain sharpen as you get closer. The night side of the earth is shaded where the sun has set. Tap anywhere on the globe to see its forecast, and keep it as one of your places if you like.

The forecast sheet has one sentence for what matters now, then rain in the next three hours, the next 24 hours (a temperature curve over the hours, with sunrise and sunset in their place among them), ten days (tap a day to open it up hour by hour), today in detail, sun and moon (day length and how it is changing, the moon's phase and the next full or new moon, all worked out on the phone), and air quality with pollen. Pull it down to refresh.

Atlas opens where you left off: the same place and layer, with the last forecasts on screen at once, even offline. Units follow your region (°C or °F, km/h, mph, m/s, knots or Beaufort, mm or inches) and can be changed at the foot of the Places sheet. Light and dark mode both have their own map. The weather layers and the last sharp close-up map are kept on disk too, so they are back at once on reopening. Coming back to the app brings the night shading, the layer and your places up to date.

With a keyboard (iPad, or a Mac running the iPad app): ⌘1–4 switch layers, ⌘= and ⌘- zoom, ⌘0 shows the whole globe, ⌘P plays the time-lapse, ⌘[ and ⌘] step through your places, ⌘R refreshes and ⌘N adds a place.

A home screen widget (small, medium, and two Lock Screen sizes) shows the place last looked at in Atlas, fetches its own fresh forecast every half hour (the sizes share one answer under a quarter of an hour old rather than each asking), and falls back on the app's last answer when offline.

## Running

Open `Atlas.xcodeproj` in Xcode and run the **Atlas** scheme. iOS 18 or later.

The app and widget share the App Group `group.app.atlasweather.Atlas`. The simulator needs nothing more; on a device, pick your team under Signing & Capabilities for both the **Atlas** and **AtlasWidgetExtension** targets so Xcode can register the group.

## Tests

```bash
scripts/test.sh
```

Runs the `AtlasTests` suite (Swift Testing) on the iPad simulator; pass another destination as the first argument. The tests never touch the network: forecasts, air quality, grids and caches all run from fixtures and temporary folders. They cover parsing, the forecast sentence, the widget's content and shared store, VoiceOver sentences and text scaling, layer keys, time-lapse frames, units, the sun's position and night shading, day length and moon phases, wind streamlines, the globe maths and base map, and the app model (places, pins, restoring state, the offline cache).

## Data sources

| What | Source | Terms |
|---|---|---|
| Forecasts, place search, temperature and wind layers | [Open-Meteo](https://open-meteo.com) | Free for non-commercial use, CC BY 4.0, attribution required |
| Air quality and pollen | [Open-Meteo Air Quality](https://open-meteo.com/en/docs/air-quality-api), from CAMS (Copernicus) | CC BY 4.0; pollen covers Europe, in season |
| Live clouds (Americas, Pacific, Asia) | [NASA GIBS](https://www.earthdata.nasa.gov/gibs), GOES-East/West and Himawari infrared, every 10 min | Open, credit NASA |
| Live clouds (Europe, Africa) | [EUMETSAT](https://view.eumetsat.int) Meteosat 0° IR 10.8, always asked for by its newest scan time (about 75 minutes behind), since the server's untimed answer is stale | Free, credit EUMETSAT |
| Rain on the globe | NASA GIBS, IMERG 30-minute precipitation estimate (a few hours behind real time) | Open, credit NASA |
| Base map | [Natural Earth](https://www.naturalearthdata.com) 1:50m land and borders on the globe; 1:10m land, borders and lakes up close | Public domain |
| Relief | [Terrarium terrain tiles](https://registry.opendata.aws/terrain-tiles/) (Mapzen on AWS Open Data: SRTM, GMTED2010, ETOPO1): bundled for the world, fetched up close | Open; credit the sources |
| Town and city names | [GeoNames](https://www.geonames.org) cities5000 | CC BY 4.0 |
| Street map up close | Apple Maps (MapKit snapshots) | Part of iOS |
| Weather in nearby towns | Open-Meteo, one request for the towns in view | As above |
| Place names for tapped spots | Apple's geocoder (CoreLocation) | Part of iOS |

The attribution lines live at the bottom of the forecast sheet and the Places sheet.

Open-Meteo's free tier counts every point of a request against a daily limit, so Atlas is careful with it: the world temperature and wind grids are kept on disk for as long as each layer stays current, a close-zoom field is fetched with a margin and reused while it still covers the view, and after a rate-limit answer the nearby towns and the world layers wait a quarter of an hour before asking again. When Open-Meteo refuses, a temperature or wind grid up to a day old is shown instead, stamped with the time it is from; with nothing kept, the layer stays empty and says it will try later rather than showing a spinner. Where no satellite sees (the far north between Meteosat and the American and Asian satellites), clouds are bridged smoothly between the nearest views on either side.

The globe draws only as often as it needs to: up to 120 frames a second while it moves, a handful when still, and it skips the work entirely when nothing on screen has changed.

## Layout

- `Atlas/Globe` – SceneKit globe and camera, base map drawing, satellite, temperature and wind overlays, the sun and night shading
- `Atlas/Services` – air quality, location and naming, the offline forecast cache, the disk caches for weather grids and finished layers
- `Atlas/Model` – day length and moon phases, what VoiceOver reads
- `Shared` – compiled into both the app and the widget: Open-Meteo fetching and parsing, forecasts, places, weather conditions, units, the data handed to the widget
- `AtlasWidget` – the home screen and Lock Screen widget
- `Atlas/Views` – SwiftUI screens: globe, forecast sheet, places and settings
- `Atlas/AppModel.swift` – app state, saved places, dropped pins, refresh loop
- `AtlasTests` – unit tests
- `scripts/test.sh` – run the tests; `scripts/make-icon.swift` – draws the app icon from the Natural Earth data; `scripts/pack-coastlines.py` – packs the 1:10m GeoJSON into `coast10m.bin`; `scripts/pack-cities.swift` – packs GeoNames into `cities.bin`; `scripts/pack-relief.swift` – builds the world height map `relief.png`
- `design/` – the HTML design explorations
