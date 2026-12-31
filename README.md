# Snowbar

I wanted to see how much snow Hunter was getting without having to open a bunch of tabs. So I built a little Mac app that puts the next 24 hours of forecast snow right in my menu bar.

The part I ended up getting most curious about was how often the forecast changed. I'd check the same Sunday a few days apart and see completely different numbers. Now Snowbar keeps track of those changes and compares the forecasts with what nearby weather stations actually recorded.

<img src="artifacts/dashboard.png" alt="Snowbar forecast panel with sample data" width="330"> <img src="artifacts/ridge-hunter.png" alt="Hunter Mountain trail map" width="330">

*Preview with sample data. I'm still working on Snowbar.*

## Snowfall alerts

Turn on **Settings → Alerts** and allow notifications on your Mac. The four defaults kick in at 1, 3, 6 and 12 inches. You can edit every minimum and title, then click **Save levels**. The highest matching level wins. Use `{resort}` anywhere in the title to insert the mountain’s name.

Pick a sample amount and click **Test notification** to preview a title before saving it. This works even with automatic alerts off.

Snowbar checks for daily snowfall reports every two hours while it’s running. The alert includes the reporting station and its distance from the resort. It can take a while for a station to post a reading, and conditions higher up can be different. If there’s no recent measurement, the app stays quiet.

## Run it on a Mac

I built Snowbar with SwiftUI and AppKit. You'll need an Apple silicon Mac running macOS 14 or later and the Apple Command Line Tools with Swift 6.

```sh
scripts/build.sh Release
open .build/Release/Snowbar.app
```

Look for the snowflake in the menu bar. Pick a home mountain, then use the gear to add your other favorites. Hover for a quick look or click to keep the panel open.

- The menu bar always shows your home summit by default. Switching mountains in the panel leaves that alone.
- Click a day to compare forecasts or choose **7 days & hourly** to see the full week.
- Scroll over the mountain names to move through your favorites. The columns button compares their summit forecasts.
- Hover over a trail to see its details, or click to pin it. The [maps](docs/TRAILS.md) work offline. Trail and grooming status comes from Snowbar’s server when you open a map. No key is needed. Turn it off under **Settings → Trail reports**.

I still check the resort's own report before heading out. A station a few miles away can have a very different day from the summit.

## Model confidence and history

Click a day on the chart, then open **Models & forecast history**. The chart and menu keep the Open-Meteo Best Match forecast. The selected day shows the spread of complete GFS, ECMWF and ICON predictions. The main estimate can fall outside this range. Confidence reflects agreement and time ahead. It does not measure the probability of snow or guarantee accuracy.

Snowbar saves up to seven days of Best Match snapshots on this Mac, separately for each favorite and elevation. It compares predictions for the same calendar date at the resort. History starts with the cached forecast if available and builds while the app runs. Removing a favorite or clearing the forecast cache deletes the corresponding history.

These features use the [free noncommercial endpoint](https://open-meteo.com/en/terms) and local storage. No account, key or paid fallback is involved. The selected elevation gets Best Match, GFS, ECMWF and ICON in one response at the chosen refresh interval. Their underlying models can still have different issue times. The comparison shows the mean of the complete model totals alongside Best Match. Rate limits and missing values can temporarily prevent comparisons.

## Forecast accuracy

Open **Forecast accuracy** below the chart for a favorite. Snowbar automatically compares station snowfall to forecasts made for the same station. The 24h archive covers three models. Saved forecasts include ECMWF and start scoring once measured reports arrive. Smaller average errors are better. Use **Snowy days only** to see how much dry weather affects the ranking.

Nearby stations can differ from ski slopes. Whistler Roundhouse scores use an approximate daily cutoff. Coverage depends on recent reports. Checks send a bounding box around US and custom resort points to RCC-ACIS, a station identifier to Environment Canada for Whistler, and station coordinates to Open-Meteo. See [matching rules and limitations](docs/DATA_SOURCES.md).

## Testing and packaging

Run from this directory with Apple Command Line Tools and Swift 6 on macOS. No package downloads. The icon is checked in.

```sh
scripts/test.sh
scripts/build.sh Debug
scripts/inspect.sh
scripts/live.sh
scripts/package.sh
open dist/Snowbar.app
```

The test script is offline. The optional inspect script briefly runs the debug app with isolated, labeled fixtures and saves its own views under artifacts. Run before opening the release copy. The optional live script makes two public weather requests for Hunter by default. Use `scripts/live.sh vail` to check Vail. Use `scripts/inspect.sh --epic` to regenerate the new resort previews in `.build/epic`. The package script runs offline tests, builds, signs and verifies the local app and creates dist/Snowbar-macOS.zip.

The included Xcode project and shared scheme are an alternate build path for full Xcode installations. The test harness runs separately via scripts/test.sh.

```sh
xcodebuild -project Snowbar.xcodeproj -scheme Snowbar -configuration Release -destination 'platform=macOS' -derivedDataPath .build/xcode build
```

## Privacy and removal

No analytics. Settings are local to the app container, with an atomic forecast file under Application Support/Snowbar. Opening a trail map sends that mountain’s name to Snowbar’s trail server, unless trail status is off. To uninstall, disable launch at login if enabled, clear the forecast cache under Settings → Data, quit, and move the app to Trash. Saved preferences may remain in the macOS app container for com.tasobuilds.Snowbar.

See [coverage and attribution](docs/DATA_SOURCES.md), [trail maps](docs/TRAILS.md), [architecture](docs/ARCHITECTURE.md) and [limitations](docs/KNOWN_LIMITATIONS.md).

## An experiment that didn’t pay off

I tried weighting the weather models by how well each had done recently. Across 273 snowy comparisons from two stations last winter, my weighting missed by 1.263 inches on average. A plain average of the models missed by 1.264. Both did better than the 1.397 from the single forecast Snowbar shows now. The weighting stays out of release builds. [Method and limits](docs/SMART_FORECAST.md).

## License

The code is public to read, but it isn’t open source. See [LICENSE](LICENSE). The bundled trail maps are a separate database under the [Open Database License](https://opendatacommons.org/licenses/odbl/1-0/). See [NOTICE](NOTICE.md) for map and weather credits. Snowbar isn’t affiliated with any resort or pass.
