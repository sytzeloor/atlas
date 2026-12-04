# Atlas

A globe-first weather app for iPhone and iPad, in a calm printed-atlas style.
Spin the globe, switch between live clouds, rain and temperature, and pull up the forecast sheet for rain in the next three hours, the next 24 hours, ten days and today's details.

Open `Atlas.xcodeproj` in Xcode and run the **Atlas** scheme. iOS 18 or later. No API keys needed.

## Data sources

| What | Source | Terms |
|---|---|---|
| Forecasts, place search, temperature layer | [Open-Meteo](https://open-meteo.com) | Free for non-commercial use, CC BY 4.0, attribution required |
| Live clouds (Americas, Pacific, Asia) | [NASA GIBS](https://www.earthdata.nasa.gov/gibs), GOES-East/West and Himawari infrared, every 10 min | Open, credit NASA |
| Live clouds (Europe, Africa) | [EUMETSAT](https://view.eumetsat.int) Meteosat 0° IR 10.8 | Free, credit EUMETSAT |
| Rain on the globe | NASA GIBS, IMERG 30-minute precipitation estimate (a few hours behind real time) | Open, credit NASA |
| Base map | [Natural Earth](https://www.naturalearthdata.com) 1:50m land and borders | Public domain |

The attribution line lives at the bottom of the forecast sheet.

## Layout

- `Atlas/Globe` – SceneKit globe, base map drawing, satellite and temperature overlays
- `Atlas/Services` – Open-Meteo client, location
- `Atlas/Views` – SwiftUI screens: globe, forecast sheet, places
- `Atlas/AppModel.swift` – app state, saved places, refresh loop
- `design/` – the HTML design explorations
