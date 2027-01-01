# The Drop: extreme arctic storm

Asked for on 2027-01-01, after the clear-sky level was finished: "Really stormy skies, blizzard snow, stormy waves with bigger swells and white water. I had much more dramatic water in the world builder project. Let's make an extreme arctic storm preset."

The clear day stays as it is, as one preset. The storm is a second one. Read `ENVIRONMENT_PLAN.md` first, above all phases 4 (water), 8 (weather and light) and 9 (finish).

## Aims

1. **Sky:** dark, torn, fast clouds with lighter gaps. Starting point: `dark_storm` in the world builder's `addons/worldbuilder/sky/world_sky.gd`. Not an even grey.
2. **Snow:** a blizzard driven sideways by the wind, in gusts, with snow blowing over the road and off the walls and ridges. Dense, but the road ahead can always be read at 432 km/h.
3. **Sea:** the world builder's storm: big swells, crests that peak and break, foam that trails off and streaks along the wind, spray torn off the crests, waves beating on cliffs. The crest of the drop (lap metres 1,100-1,800) looks straight at it, so that view counts most.
4. **The land joins in:** trees sway harder, wind socks and blown snow agree on one wind direction.

## Rules

- The clear day must look and cost the same as before. The storm's extra work runs only in the storm.
- Look only: handling, AI lines, records, the track and its collision don't change.
- **The road is not flooded.** At the foot of the drop the low edge of the banked road is about 1 m over the sea's level (lowest point -65.22 at (-502, 1293), sea -66.2), and a full storm is 12.8 m high. So the big sea breaks at some distance from the road, white water runs on towards it, and spray is thrown up at the low wall. Solid water never comes through road or walls.
- No TAA. Anti-aliasing stays MSAA 4x and SMAA.
- Frame time is a goal, not a gate: about 8 ms GPU in a race with 8 ships (RTX 3080, 1080p, High shadows; the clear day takes 5.3-5.5), and no longer single frames than the clear day has.
- The world builder repo is read-only. Copy what is needed.

## Phases

One subagent at a time; the lead session checks each phase in the game and commits locally.

| | What | State |
|---|---|---|
| A | First look: sky, snow and sea together, good enough to judge the mood | done |
| B | Sea: waves from the crest less even and with more white water, spray at the foot of the drop as a highlight of the lap, spray on cliffs that looks like water, water by the road's wall, shore and ice | |
| C | Sky, snow and sound: no brush strokes in the blown snow, no moon and bright patch at the start, far mountains and the sea's mirror picture in storm light, snow off ridges and treetops, wind and surf to hear; speed; all checks | |

**The user on phase A (2027-01-01):** the mood is right, and it should **not** get wilder: keep how dense the snow is and how far one sees. They like the list of improvements above. A race on The Drop starts in the clear day or the storm **at random, for now**; no row in the menu.

## Notes from each phase

### Phase A: first look

**What there is.** A weather called "Arctic storm", `resources/weather/storm_the_drop.tres`, in the level's list of weathers. The default stays the clear day. Start the game with `FTF_WEATHER=storm_the_drop`, or choose it in the debug overlay. It can come and go in the middle of a race.

**Sky and light.** `dark_storm` from the shared sky, with the level's own values on top (`sky_values` in the weather file).

| Setting | Value | Why |
|---|---|---|
| `exposure`, `ambient_energy`, `sun_scale` | 2.0, 0.86, 0.16 | The world builder's values gave warm, bright snow here. Almost all light now comes from the sky, a faint sun is left for soft shadows |
| `fog_color`, `zenith_color`, `horizon_color`, `cloud_shadow_color`, `sun_tint` | colder and bluer than `dark_storm` | The level's sun made clouds and haze brown |
| `coverage`, `cloud_density`, `cloud_detail` | 0.86, 2.6, 0.7 | A few torn gaps in place of an even grey |
| Sun's place | unchanged | Shadows painted into far mountains and the sea's mirror picture still fit |

**Snow.** Four layers, all on one wind (24 m/s, blowing to the same side as on the clear day, from the sea to the land).

- Flakes near and far, driven sideways. Look: `weather/drop_storm_snow.tres`. `max_length` is 1.0 m: with 2.4 m the picture at 432 km/h was all white lines and the sea was gone.
- Gusts (`gusts`, `gust_seconds`, `lull_fog`): haze, flakes, veils and the trees' wind come and go together. The haze is 0.0020 in a gust and 0.0005 in a lull.
- Veils (`snow_veils`): torn sheets of snow passing by at 34, 85 and 210 m, low along the horizon and nearly none where one looks down at the sea.
- Drift (`snow_drift`): streams of snow over the road and other level ground from 10 to 330 m ahead. None on walls and steep rock, where they hung like curtains, and none on the sea.

**Sea.** The world builder's storm at full strength, with its foam, spray and bursts. `land/sea/drop_storm.gd` is made when a weather has `sea_storm` above 0 and freed when it goes. It has its own material, waves and map. The calm sea's are left alone.

- `drop_storm_sea.res` is a second map of depths and ways to the shore, made by `tools/the_drop/make_storm_sea.py` and `bake_storm_sea.gd`. The bottom rises slowly, so waves break far out. **The low road counts as a shore:** waves break in front of it and lose their height over about 20 m, and under the road the water lies still.
- Numbers on top of `drop_storm.gd`: `SWELL_M` 2.0, `HEIGHT` 1.35, `FOAM` 7, `FOAM_LASTS` 3.2. They are well over the world builder's 1, because the sea is seen from 300 m up, where normal foam is lost.
- White water is lit from inside and mirrors nothing, and light shines through thin crests (the `STORM` parts of `drop_sea.gdshaderinc`).
- `drop_storm_bursts.gd` throws up spray at 1,137 places: cliffs, headlands, and 41 along the road's wall. At the road it is thrown higher (`wall_burst_m` 20), or the driver wouldn't see it over the wall.
- **Ice:** the loose floes are hidden in the storm. The ice foot on the shore stays, and the waves run up to it.

**How to change it.** Sky, snow, gusts: the weather file, no build step. Waves, foam, spray: the constants in `drop_storm.gd`. Where waves break: `storm_sea` in `tools/the_drop/land_config.json`, then

1. `python tools/the_drop/make_storm_sea.py`
2. `godot --headless --path . -s res://tools/the_drop/bake_storm_sea.gd`
3. `godot --path . -s res://tools/the_drop/sea_clearance.gd -- storm` (needs a window), then `python tools/the_drop/sea_clearance.py storm`. It must say PASS. Also after a change of `SWELL_M` or `HEIGHT`.

**Costs.** Races of 80 s with 8 ships at 1920x1080 and shadows, three rounds in turn, averages (RTX 3080; the smallest PC the game is meant for wasn't tested):

| | GPU | Half of all frames under | 95 % under |
|---|---|---|---|
| Storm | 6.21 ms | 7.85 ms | 10.3 ms |
| Clear day, now | 5.42 ms | 6.47 ms | 10.0 ms |
| Clear day, before phase A | 5.46 ms | 6.54 ms | 10.2 ms |

Single frames of 0.2 to 1.1 s came in 4 of 9 storm races and 2 of 8 on the clear day. The game's own scripts took their normal time in the two that were recorded. The cause isn't known. The lead session's own races afterwards, without a log file (`--log-file NUL`), had none: 4 in the storm (GPU 5.96 to 6.36 ms) and 3 on the clear day (5.36 to 5.50 ms), longest frame 15.3 ms in both. In phase 9 such frames came from writing the log to a slow disk, which may be the cause here too. One of 334 ms also came on Utopia in snow, again in a race that wrote a log file, so it isn't the storm. C should still watch for them.

**Checked.**

- Clear day: ten pictures from fixed places, before and after, are the same in every pixel.
- Water under the road in the storm: 0.97 m of room where it lies still, 1.04 m where it moves, over all 17 winds. The same test with waves let in under the road on purpose fails, as it should. Clear day: 0.365 m.
- `check_clearance.gd` and `check_forest.gd` 0 intrusions, `check_dressing.gd` PASS.
- Clear day, storm, clear day without leaving the race: everything is set back, but for running clocks and values the clear day doesn't use. Longest frame after the change 17 ms.
- No errors or warnings in the storm races, or in a race on Utopia in heavy snow.

**Known faults.**

- The sun is still a white disc like a moon near the start, with a bright patch on the road below it.
- In a strong gust the veils can look like brush strokes. They hang on a cylinder around the camera.
- The far mountains and the sea's mirror picture keep the clear day's painted light.
- Water close to the road's wall is rather flat between waves. That is the price of the dry road.
- From the race camera the spray at the foot of the drop is only seen at times, and not in every lap.
- Spray on a cliff has the same colour as snow and looks like a soft white cloud more than like drops.
- From the crest the breaking waves are even, parallel lines.
- No snow is blown off ridges and treetops.
- The storm has no sound of its own: no wind, no surf.

**Not tested.** Other graphics settings, the close and nose views, the cameras after the finish, an exported build, a person driving it.

**For B.** The wall's spray is the first thing to make stronger: the places at the road (`AT_ROAD`) in `drop_storm_bursts.gd`, `wall_burst_m` in the config. Break up the parallel lines. Any change of the map needs the wave check.

**For C.** Snow's wind must stay the same while it falls: the flakes' places are worked out from wind times time, so a changing wind makes them jump. That is why gusts change how much snow there is and not its speed. Keep `wetness` at 0.15 or less, or the road's mirror effect switches on and costs more.

### After phase A

- **Random weather:** `random_weather` in `resources/track_fx/the_drop_environment.tres` lists the clear day and the storm, each as likely. `EnvironmentState.install(..., true)` picks, and only the race modes ask for it; tools that install it themselves still get the default. A restart picks again. **Tests of a race must name their weather:** `FTF_WEATHER=snow_the_drop` is the clear day, `FTF_WEATHER=storm_the_drop` the storm.
- **Bug found by the user: a clear circle around the ship in the snow on the road.** The streaming snow is drawn over the finished picture from its depth, and was left out close to the camera so that it wouldn't lie on the ships. Now the road's own shader (`shaders/track/track_surface.gdshader`) draws the nearest part, which runs under the ships, and hands over to `precip_far.gdshader` between 10 and 24 m. Both use the same pattern, `shaders/env/snow_drift.gdshaderinc`; change it there. Close by, a stream is many thin threads, so the markings on the road stay readable. The shared shader values are `env_snow_drift` and `env_drift_mps`.
