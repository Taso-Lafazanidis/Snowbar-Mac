# Data coverage · checked 2026-12-12

## Forecasts

[Open-Meteo Forecast API](https://open-meteo.com/en/docs) supplies hourly Best Match estimates. Data by [Open-Meteo](https://open-meteo.com/) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), with local unit conversion, time-zone conversion, rounding and aggregation. Review the [free endpoint terms](https://open-meteo.com/en/terms) and [pricing](https://open-meteo.com/en/pricing) before any distribution or commercial use. Snowbar is noncommercial. The portfolio page runs no forecast requests and uses synthetic demonstration data. The free endpoint lists limits below 600 calls per minute, 5,000 per hour and 10,000 per day.

The client requests UTC Unix timestamps, one preceding day and nine forecast days to cover seven resort-local days and their right boundaries. Each elevation is a separate query at a representative resort point. Statistical elevation adjustment is approximate, particularly for complex terrain. No measurement stations are implied. Fetch time comes from the Mac, and the model issue time is unknown.

| Field | Unit and use |
| --- | --- |
| temperature_2m, apparent_temperature | Celsius, point temperatures at the displayed hour |
| snowfall | cm accumulated over the preceding hour |
| rain | mm for the preceding hour, separate from snow |
| wind_speed_10m, wind_gusts_10m | km/h, wind and gust estimates |
| wind_direction_10m, weather_code | degrees and WMO code, retained in snapshots |

Night covers the future part of 6 PM–6 AM local, including the remainder before 6 AM. Calendar days include earlier modeled hours of today. Snowfall windows use the fraction of each interval overlapping the window, assuming a uniform rate within a partial hour. An incomplete snow window displays a dash. Temperature extrema and gusts use available samples. Displayed values round only after aggregation.

## Resort coverage

The four original locations below use America/New_York. Coordinates are resort reference points for both elevation scenarios. These are not surveyed lift locations. Elevation sources and public links were checked separately. Whiteface uses peak height, above its lift terminus. Killington uses Skyeship as its base.

| Resort and coordinate source | Base / summit, ft | Browser links |
| --- | --- | --- |
| [Belleayre](https://xionia.com/snow-atlas/resorts/belleayre-mountain-ski-center/) 42.13086, −74.51154 | [2,025 / 3,429](https://www.belleayre.com/mountain/trail-map-and-mountain-stats/) | [Report](https://www.belleayre.com/mountain/conditions/) · [Cams](https://www.belleayre.com/mountain/web-cams/) |
| [Hunter](https://slopeward.com/resorts/hunter-mountain-ny) 42.2045, −74.2107 | [1,600 / 3,200](https://www.huntermtn.com/the-mountain/about-the-mountain/mountain-info.aspx) | [Report](https://www.huntermtn.com/the-mountain/mountain-conditions/snow-and-weather-report.aspx) · [Cams](https://www.huntermtn.com/the-mountain/mountain-conditions/mountain-cams.aspx) |
| [Killington](https://xionia.com/snow-atlas/resorts/killington/) 43.625, −72.797 | [1,165 / 4,241](https://killington.com/mountain-stats) | [Report](https://killington.com/mountain-report) · [Cams](https://killington.com/webcams) |
| [Whiteface](https://slopeward.com/resorts/whiteface-ny) 44.3748, −73.8794 | [1,220 / 4,867](https://whiteface.com/mountain/mountain-stats/) | [Report](https://whiteface.com/mountain/conditions/) · [Cams](https://whiteface.com/mountain/webcams/) |

Map data where applicable © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright) under ODbL. Custom locations and links are user-supplied. Cameras and other official reports remain external. [Trail maps](TRAILS.md) use a bundled OpenSkiData database under ODbL and optional third-party trail reports through Snowbar’s server. No video streaming. No third-party runtime libraries.

## Model comparison · 2026-12-20

The selected forecast requests Best Match, GFS Global, ECMWF IFS 0.25° and ICON Global in one response. The app refreshes them together at the selected interval or on manual refresh. Individual model runs can have different issue times. Background favorites use smaller Best Match requests. Switching to one can trigger a combined request. Comparisons are hidden when the forecast is stale or the fetch timestamps differ.

The chart uses Best Match. The mean and range use complete resort-local calendar days from GFS, ECMWF and ICON. At least two are required. Snowbar averages before rounding and displays the number of contributors.

Confidence is a heuristic. A gap between Best Match and the mean of at least 1.27 cm and at least 40% of the larger estimate gives Low. A lead of five or more days or model spread above the larger of 5.08 cm and 60% of the maximum also gives Low. High requires all three, today through two days ahead, spread at most the larger of 1.27 cm and 20% of the maximum, and gap at most the larger of 0.635 cm and 20% of the larger estimate. Other valid cases are Moderate. Missing Best Match suppresses the rating. The thresholds have not been calibrated against future snow.

The local request budget estimates 4 units for a combined forecast, 1 for a plain forecast, 5 for the five-model station request and 4 for a previous-runs request. All normal app requests to Open-Meteo share persistent rolling limits of 450 units per minute, 4,000 per hour and 8,000 per day. The last limit amounts to at most 248,000 estimated units in 31 days. This keeps room under the free tier. Other apps or devices on the same IP can consume quota independently. No paid endpoint is configured.

History retains the first baseline and roughly hourly Best Match totals for up to seven days, in centimeters, keyed by local day start. The change compares against the latest saved forecast at least 24 hours older, falling back to the previous snapshot. Timestamps are fetch times.

## Forecast accuracy · 2026-12-18

Snowbar checks each saved resort after the main forecast queue drains and roughly every 12 hours while running. The station comparison is independent of the base and summit selectors. It scores forecasts at the station's coordinates and elevation. A station may see very different conditions from the ski area.

- [RCC-ACIS MultiStnData](https://docs.rcc-acis.org/acisws/) gets a bounding box around the resort, including custom locations. Within 10 miles, prefer a consistent station with recent reports, nearby elevation and short distance. Use its most common known observation hour and require at least three reports. Snowfall is converted from inches to cm. Unknown times, missing or flagged measurements and clock-change windows are excluded. Trace counts as zero.
- [Environment and Climate Change Canada](https://api.weather.gc.ca/collections/climate-daily) supplies TOTAL_SNOW at Whistler Roundhouse (1108906, 1835 m). The reporting cutoff is unknown, so scores use approximate local calendar days. No snow-depth differences or modeled observations are used.
- [Open-Meteo Previous Runs](https://open-meteo.com/en/docs/previous-runs-api) provides an initial comparison for up to 30 completed report dates. Each preceding-hour snowfall was predicted 24 hours before that hour. These totals can span forecast runs. Archived rankings use Best Match, GFS and ICON because ECMWF snowfall coverage was incomplete.
- Saved forecasts use a simultaneous four-model request at the station. Snowbar freezes the first complete prediction within 24 hours before the reporting period begins. The exact lead depends on when the Mac is running. Missing historical forecasts never fill gaps in this sample. Only fully observed periods with all required forecasts count. Rankings sort by mean absolute error in snowfall, lower first. Snowy days only excludes zero and trace observations.
- A station or reporting-hour change starts a new series. The cache retains up to 180 days at the last successful refresh. Reports can be revised. Remove a favorite or clear the forecast cache to remove its records. Forecast verification has no paid fallback, account, or separate server.

### Optional snowfall notifications

While enabled, Snowbar checks RCC-ACIS or Whistler Roundhouse for each favorite about every two hours, including the current report date. It uses 30 days of history to select a station, preferring the one used for verification. Only the latest completed measurement less than 24 hours old can trigger an alert. Whistler shows the reported calendar date because the exact cutoff is unknown. This is a daily total, not a rolling measurement up to the moment of delivery.

Notifications stay local. Snowbar saves the last notified report end per resort on the Mac so refreshing or reopening the app won’t repeat it. These checks make no additional Open-Meteo requests.

