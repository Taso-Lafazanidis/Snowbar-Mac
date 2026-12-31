# Trail maps in Snowbar 1.6

Scroll below the forecast and click the up arrow beside the map heading to bring it into view. Hover a line to see its name and difficulty. Click to pin or unpin. Zoom and drag to explore, or use **Find a trail** to center a named run. Dashed lines are lifts. On plan views the compass shows north. Some lines have no name or difficulty in the source.

Maps open automatically for all 41 built-in mountains. For a custom resort choose a mapped area within approximately 25 km of its coordinates. This is saved locally for that favorite. If no matches appear, check the coordinates or use the resort's own map.

## Mountain silhouette

Hunter uses a front-facing schematic based on the two trail maps supplied for the project. The marked F Lift and Kaatskill Flyer finish at the summit plateau. Hover or click F and KF for the lift name. Hunter East is on the left, with West and North descending to the right. This perspective has no compass or uniform scale. Distances, intersections, snow and slope shapes are illustrative. Follow posted signs and the resort map on the mountain.

The Hunter drawing uses the same offline catalog. Resources/Hunter.json contains custom drawing coordinates keyed to each path name and its original endpoints. The app falls back to the regular plan view if the complete layout cannot be matched. Check these matches and update the drawing after rebuilding the atlas. The reference images are not bundled.

Most resorts show one illustration. Choose a named area on the five large maps that split the terrain into sections. Whistler and Blackcomb share one illustration. The illustrated views use the position and elevation of mapped paths, with a separate viewing angle and vertical scale for each resort.

Outside Hunter, the foreground ridge follows the upper outline of the mapped runs and lifts, with a small margin for illustrated snowcaps. It scales and pans with the routes. The distant range, snow, shading and tree line are decorative. They do not describe real elevation, slope angle, snow cover, vegetation or boundaries. This uses the existing atlas offline.


## Trail status

Opening the map of a built-in mountain asks Snowbar's server for that mountain's status. The server holds the only provider key and shares one saved copy between everyone for up to an hour. Snowbar asks at most every five minutes per mountain, keeps reports in memory, sends no cookies or keys, and rejects redirects. Hovering makes no requests. Turn it off in **Settings → Trail reports**.

The snowcat marks grooming. Each flag can be unknown independently. Snowbar requires a unique name match after normalizing punctuation, accents and case, the correct mountain, and a source observation on the same resort-local day less than six hours old. Missing, stale, future, ambiguous or unmatched reports stay unknown. Lifts and custom favorites have no status integration. A timestamp indicates a source observation, not the time a groomer passed.

Coverage and conditions can change. Check official reports, on-site signs and patrol directions before riding. These maps are for previewing terrain.

## Offline database and attribution

Data from [OpenSkiData](https://openskidata.org/) / [OpenSkiMap.org](https://openskimap.org/), © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright) (ODbL), Skimap.org, Who’s On First, © Mapterhorn. See the [source credits and licenses](https://openskidata.org/#license). The derived database in Resources/Trails.json and Resources/Trails.pack is available under [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). Both files and the conversion script are included in the source archive.

The 2026-12-12 snapshot contains 4,258 ski areas. The named runs in this version total 53 at Belleayre, 57 at Hunter, 148 at Killington and 96 at Whiteface. Counts reflect mapped names and can differ from official inventories. Source operating tags filter the underlying infrastructure only. They never supply today's operating or grooming flags.

To rebuild, follow OpenSkiData's current download rules. Save the full [runs](https://tiles.openskimap.org/geojson/runs.geojson) and [lifts](https://tiles.openskimap.org/geojson/lifts.geojson) GeoJSON exports once in .build/map-source. Avoid repeated downloads. From the project root run the following commands.

```sh
python3 scripts/atlas.py .build/map-source
scripts/test.sh --all-maps
scripts/build.sh Release
```

The importer expects one feature per line in the export format. It groups downhill, snow park and lift geometries by ski area, projects them into local coordinates, rotates each map for readability and compresses the records separately. Review preset matches, attributions, geometry and tests before packaging an updated database.
