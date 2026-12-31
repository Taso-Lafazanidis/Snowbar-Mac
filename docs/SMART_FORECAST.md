# Smart Forecast · local experiment

The menu, resort charts and model confidence display are unchanged. Smart runs in the station verification job while Snowbar is running. It uses the free noncommercial Open-Meteo endpoint, adding Canadian GEM Global to the same station request and extending it to eight days. It uses no account, payment or additional server. [Open-Meteo terms](https://open-meteo.com/en/terms) and [station data sources](DATA_SOURCES.md) apply.

## How predictions are compared

For each station, Snowbar saves the first usable forecast for a reporting window ending in 24–48, 72–96 or 120–144 hours. The labels refer to the lead to the middle of the window, rounded to days. Predictions are frozen before the observation window starts. Each requires Best Match plus at least two complete model totals from GFS, GEM, ICON and ECMWF. Best Match may share inputs with another model. Agreement between them does not imply independence.

- Best Match uses the station's standard Open-Meteo forecast.
- Equal averages all available full-day inputs.
- Smart uses the same inputs. It learns separately per station and lead from reporting periods that ended 1 to 90 days before prediction, with complete forecasts for all inputs being used. The first prediction defaults to Equal. Each model's absolute error sum in cm is regularized with ten days at the pooled mean absolute error. Divide by the number of days plus ten, add 0.5 cm, take the reciprocal and normalize all weights to sum to one.
- The score is mean absolute error over identical matched station days. The snowy-day filter affects only evaluation. Trial records expire after 180 days on refresh. Changing stations or clearing the cache resets them. No score promotes a method automatically.

## Historical replay · November 2, 2025 through April 15, 2026

Snowbar's Swift prediction function ran in time order on 285 distinct station-days with 851 lead-specific forecasts. The table shows average absolute error in inches. Positive percentages mean less error than Best Match.

| Station near | Lead | Matched | Best Match | Equal | Smart | Error reduction |
|---|---:|---:|---:|---:|---:|---:|
| Hunter | 1 day | 125 | 0.348 | 0.326 | 0.323 | 7.1% |
| Hunter | 3 days | 127 | 0.463 | 0.413 | 0.413 | 10.9% |
| Hunter | 5 days | 127 | 0.442 | 0.468 | 0.468 | −5.8% |
| Stowe | 1 day | 156 | 0.505 | 0.488 | 0.488 | 3.4% |
| Stowe | 3 days | 158 | 0.552 | 0.525 | 0.525 | 4.8% |
| Stowe | 5 days | 158 | 0.685 | 0.639 | 0.639 | 6.6% |
| Combined | All | 851 | 0.5085 | 0.4849 | 0.4846 | 4.7% |
| Measurable snow only | All | 273 | 1.3970 | 1.2640 | 1.2632 | 9.6% |

The weighted blend improved on Equal by only about 0.0003 inches on average. The data do not establish that dynamic weighting improves future results. The 851 comparisons reuse observation dates at several leads. They are not independent storms.

### Limits and reproduction

NOAA NCEI daily snowfall for Lexington 1.5 N (US1NYGR0014, 7 AM Eastern) and Stowe 0.2 SW (US1VTLM0001, 8 AM Eastern) was cross-checked with RCC-ACIS. The replay excludes missing, flagged and non-24-hour windows and counts trace as zero. Neither station measures summit snowfall. Live station selection can differ, particularly at Stowe.

[Open-Meteo Previous Runs](https://open-meteo.com/en/docs/previous-runs-api) supplies each hour at a fixed lead. Sum the 24 preceding-hour values ending at the station cutoff. The archive can combine runs and differs from a live snapshot. ECMWF's archived snowfall was unavailable for this comparison. Inputs were Best Match, GFS, GEM and ICON, with ICON missing on three usable one-day records. The replay uses the earliest hourly prediction time for the learning cutoff, with a 24-hour reporting buffer. Actual publication and revision times are unknown. Historical scores stay out of the live cache.

Run the following with the local replay input JSON. Each record contains station, local date, lead in days, reporting end in Unix seconds, observed snowfall in cm and a dictionary of input forecasts in cm.

```sh
xcrun swiftc -swift-version 6 Core/*.swift Tests/Replay.swift -o .build/replay
.build/replay inputs.json > days.csv
```

Weather data by [Open-Meteo](https://open-meteo.com/) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), aggregated, converted and blended. Station data from [NOAA NCEI](https://www.ncei.noaa.gov/) and [RCC-ACIS](https://www.rcc-acis.org/).
