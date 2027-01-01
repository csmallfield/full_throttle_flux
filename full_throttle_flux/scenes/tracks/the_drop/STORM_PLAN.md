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
| B | Sea: waves from the crest less even and with more white water, spray at the foot of the drop as a highlight of the lap, spray on cliffs that looks like water, water by the road's wall, shore and ice | done |
| C1 | Picture: no brush strokes in the blown snow, no moon and bright patch at the start, far mountains and the sea's mirror picture in storm light, snow off ridges and treetops, finer drops at the foot | done |
| C2 | Sound: wind and surf to hear. Then speed and all checks | done |

**The user after driving it (2027-01-01), which overrules what the phases below say about snow:** the snow felt weak and like another system than the game's own weather. So the sheets of snow in the air (veils), the snow streaming over the road (drift) and the plumes off ridges and treetops are **gone**, with their code, maps and tools. The storm now uses the game's own falling snow at full strength (`drop_storm_snow.tres`: the values of `precip_snow.tres`, but all of its flakes, a little larger, carried by the wind; then halved with `precipitation = 0.5`, since full strength was "a bit much"), full frost on the road as in the old blizzard, and thicker, lighter fog that changes only a little with the gusts. The stormy sea, its spray and the sound stay. Don't bring the extra layers back.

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
- **Bug found by the user: a clear circle around the ship in the snow on the road.** The streaming snow is drawn over the finished picture from its depth, and was left out close to the camera so that it wouldn't lie on the ships. Now the road's own shader (`shaders/track/track_surface.gdshader`) draws the nearest part, which runs under the ships, and hands over to `precip_far.gdshader` further out. Both use the same pattern, `shaders/env/snow_drift.gdshaderinc`; change it there. Close by, a stream is many thin threads, so the markings on the road stay readable. The shared shader values are `env_snow_drift` and `env_drift_mps`.
- **The same bug once more, and its real cause.** The user still saw a ring that wiped the road. `precip_far` is drawn on a cylinder of 30 m around the camera, and a road inside that hides it. The road's own part ended at 24 m, so from 24 to 30 m there was no snow at all. The fine threads close by also took away 60 % of it. Now the road draws it out to 36 m and hands over until 56 m, the threads keep the amount the same, and in the storm the cylinder is four times as tall, for roads that go steeply down. `tools/the_drop/snow_ring.gd` measures in the finished picture how much snow lies on the road by distance; run it after any change to this snow. **Nothing in `precip_far` can show on things closer than 30 m.**

### Phase B: the sea

Only the sea changed. Snow, sky, light and how far one sees are as the user liked them.

**Waves from the crest.** The long waves came from nearly one direction and the coast's waves were one even train. Now crests are short, cross each other and differ in height and spacing, and big sets follow small ones.

| In `drop_storm.gd` | Value | What it does |
|---|---|---|
| `CROSSING` | 0.75 | How far the long waves' directions are spread. 0: all from one side, as before |
| `SWELL_TURN` | 38 | Degrees the swell comes in beside the wind's waves |
| `UNEVEN` | 0.85, 1.0 | How unlike each other the coast's waves are, and how patchily the open sea breaks |
| `SPILLS` | 1.7 | How far white water comes down the front of a breaking wave |
| `SPRAY_LIGHT` | 1.7 | Spray off the crests was grey against white water |

- Old foam now trails off in rows along the wind (`WATER_TORN` in the world builder's `water_body.gdshaderinc`, set for the storm only).
- The coast's even waves start closer to the shore, so more of the view is open sea (`open_near` in the config).
- All of this is in `addons/worldbuilder/water/` as options marked "(Full Throttle Flux)" which are off by default: `SeaWaves.crossing`, `SeaWaves.uneven`, `SeaTiles.spills`, `WATER_TORN`.

**Spray at the wall and on cliffs.** `drop_storm_bursts.gd` is new. It no longer uses particles. At each of 1,131 places there are five upright cards, and `drop_storm_burst.gdshader` works out from the sea's clock when a wave came, how high it throws and where each drop is by now. So it is in step with the waves, costs no script time and looks the same at every frame rate.

- The picture `drop_splash.png` shows how fast each drop is thrown, not where it is. Stretched by the time gone by and falling as a whole, every drop flies its true way: up fast, slower, over, down. Films tear first, then fingers, drops last. The wind carries them inland. The fifth card is mist.
- Made by `python tools/the_drop/make_splash.py`, then imported.
- **Why there is always something to see at the foot:** the driver is there for less than two seconds and waves come every 8.5 s. So waves reach the wall at a slant (`road_slant_s`: 10 s later for every 100 m along it), and each place throws twice per wave, the second time half a wave later and high where the first was low. At the wall it goes up to about 40 m. The first burst can be seen from the crest at 1,330 m.
- Water blown over the wall is thinned to an eighth (`over_road`), so the road and the racing line stay clear.
- Drawn in patches of 180 m, so trees in front of and behind it sort properly.

**Bug from phase A, fixed:** one of the places "at the wall" was under the middle of the road (lap metre 1,988) and threw water up through the deck. `make_storm_sea.py` now only keeps places outside the wall that face it (35), and stores how high the wall is at each.

**Water by the wall and along the shore.**

- More of each wave reaches the wall: `road_left` 0.55 (was 0.12), `road_depth_m` 1.1 (was 0.7), `road_flat_m` 4, `road_slope` 0.12, `road_dies_m` 16.
- White water in the last 15 to 40 m: each wave pushes it in, then it runs back and tears into strings (`shore_wash` in `drop_sea.gdshaderinc`, `STORM` part).
- Water runs off the ice foot after each wave (`drop_storm_foot.gdshader`, put on for the storm only). Its snow is partly washed off.
- The loose floes stay hidden.

**How to change it.** As in phase A. New in `storm_sea` of `land_config.json`: `road_slant_s`, `open_near`; `wall_burst_m` is now the height of the spray at the wall in metres. Height on cliffs: `cliff_throws`, brightness: `bright` and `wall_bright`, all in `drop_storm_burst.gdshader`.

**Costs.** Races of 80 s with 8 ships at 1920x1080 and shadows, three rounds in turn, without a log file (RTX 3080; the smallest PC the game is meant for wasn't tested):

| | GPU | Half of all frames under | 95 % under | Longest |
|---|---|---|---|---|
| Storm | 6.06, 6.11, 6.16 ms | 7.7 ms | 10.3 ms | 16.7 ms |
| Clear day | 5.58, 5.46, 5.53 ms | 6.6 ms | 10.0 ms | 14.7 ms |

That is no more than the storm took after phase A (5.96 to 6.36 ms): the new waves and white water cost what the particles saved. The splash picture was touched up after these races; two more in the storm gave 6.06 and 6.14 ms, longest frame 15.0 ms.

**Checked.**

- Waves in the storm: PASS, least gap 0.405 m. In phase A hardly any moving water came near the road, so that test was easy to pass. Now water moves right up to the wall, and the highest it gets there over all 17 winds is 0.95 m. Clear day: PASS, 0.365 m as before.
- Clear day: ten pictures from fixed places, before and after. Eight are the same in every pixel. Two differ in one pixel by the smallest step there is (1 of 255); the old version does that between two runs of its own too.
- `check_clearance.gd`: 729 meshes, 0 intrusions.
- A storm race with a log file: no errors, no warnings.
- Clear day, storm, clear day without leaving the level: the clear day comes back with its floes, ice and sea; longest frame after the change 17 ms.
- Spray at the foot: six passes at different times of the waves, 30 pictures looked at, and the filmed race. It was in all of them; in two of the six passes it was clearly smaller.

**Known faults.**

- Late in their fall the single drops at the wall can look like thick snowflakes.
- In front of snowy slopes the spray is white on white. It reads best against dark rock and sky.
- The second burst at the wall is meant to be the wave thrown back, but no such wave is drawn. One only sees this from outside over the sea.
- Behind the lowest part of the curve (from lap metre 1,980) there is no spray: the road already climbs there.
- The water running off the ice foot is hard to see from the road.
- The far mountains and the sea's mirror picture still have the clear day's light (phase C).

**Not tested.** Other graphics settings, the close and nose views, the cameras after the finish, an exported build, a person driving it.

**For C.** The times of all bursts come from `sea_beat` and the map's seconds to the shore, so surf sounds can be timed from the same numbers (`SeaWaves.hit_at`; the places are in `drop_storm_sea.res`, those at the road have `wall_tops` above 0). If the storm's light changes, look at `bright`, `wall_bright` and `SPRAY_LIGHT` again. Any change of the map, `SWELL_M`, `HEIGHT`, `CROSSING` or `UNEVEN` needs the wave check; it takes about five minutes.

**Checked again by the lead session:** both wave checks (0.405 m and 0.365 m), clearance, two races each without a log: storm 6.13 and 6.29 ms GPU, clear day 5.48 and 5.44 ms, longest frame 15.4 ms; storm, clear day and Utopia with a log: no errors or warnings. Frames of 0.1 to 0.3 s came only in two of those three runs with a log (clear day and Utopia), not in the storm.

**Left for C from this phase:** single drops close to the camera at the foot look like thick snowflakes; they should be stretched along their way or be finer.

### Phase C1: the picture

Same mood and, as far as it can be measured, the same amount of snow. No sound yet (C2).

**Blown snow without brush strokes.** The veils were noise on a cylinder round the camera, which looks like strokes fanned across the sky. Now there is a cube of snow (`weather/drop_veils.res`, 7 MB) that was stirred like real air, with sheets, wisps and grain. `blown_snow()` in `precip_far.gdshader` cuts it into eight slices that stay where they are in the air: the camera comes up to them, they open and go past. So there is depth, nothing points at one place, and no cylinder shows.

- On for a weather that has `veil_noise`. Without it the old veils are drawn, so no other weather changes.
- Made by `python tools/the_drop/make_veils.py`, then `godot --path . -s res://tools/the_drop/bake_veils.gd` (this needs a window, without one the cube comes out empty).
- How much: `snow_veils` in the preset as before, or `air_strength` in the shader. How large sheets and wisps are: the three numbers 790, 290 and 88 (metres) in `blown_snow()`.

**No moon.** The storm's sky no longer draws the sun's disc or the glow round it, and the sun leaves no bright patch on the road. A faint, wide, lighter area in the cloud is left. The preset has two new lists for this, `sky_material_values` and `sun_values`. They are put back when the weather changes. The scene as a whole is as bright as before.

**Storm light on what's far away.** The mountains' picture had the sun's shadows painted in. `make_storm_light.py` takes them out again (`far_open.png`), and `far_land.gdshader` uses that in the storm, with slopes that are lit from all of the sky instead of from one side (`flat_light`). The land mirrored in the sea no longer has sunny sides either. Haze is as it was. `drop_storm.gd` turns this on and off.

**Snow off ridges, cliffs and treetops.** New: `land/drop_plumes.gd` and `drop_plumes.gdshader`. 314 places (95 ridges, 69 cliffs, 150 groups of trees), each one card along the wind with the same snow on it as in the air, so neighbours join to one torn sheet. A gust brings more of it, here sooner and there later; in a lull about a fifth is left. No particles.

- `python tools/the_drop/make_plumes.py` picks the places (40 seconds): crests as the wind sees them, that a race camera can see, and whose snow doesn't fly through the road's space. `--preview DIR` draws a map. Run it again after changes of the land, the forest or the track.
- How thick, wide and bright: `thick`, `wide`, `bright` in the shader, for ridges, cliffs and trees. If `wide` changes, change it in `make_plumes.py` too, which checks the road's space with it.

**Finer drops at the foot.** Close by, the picture's drops were blobs as large as a hand. Now `fine_drops()` in `drop_storm_burst.gdshader` puts drops of 5 to 15 cm there, most of them small, drawn out along the way they fly, as many as the picture has water. Thick water stays as it was, and so does everything further off. `drop_m` is half their thickness, `drop_shutter` how far they are drawn out. Thin lines along the cards' upper edge, which phase B had too, are gone.

**Snow that ships throw up.** Found in the review: behind other ships at the top of the drop it was a heap of round white balls. A weather can now bring its own look for it (`kicked_snow` in the preset, read as a race starts). The storm's is `weather/drop_kicked_snow.tres`: paler, gone sooner, carried off by the wind, and torn by the same cube of snow as the veils (`torn_by`, in `shaders/fx/dust_puff.gdshader`). Dust, spray and the snow on other tracks are as before.

**Costs.** Races of 80 s with 8 ships at 1920x1080 and shadows, in turn, without a log file (RTX 3080), with the lead session's change of the snow on the road in it:

| | GPU | Half of all frames under | 95 % under | Longest |
|---|---|---|---|---|
| Storm | 6.33, 6.16, 6.31 ms | 7.7 to 8.3 ms | 10.9 ms | 14.8, 14.8, 18.7 ms |
| Storm before C1 | 6.39 ms | 7.7 ms | 10.2 ms | 14.1 ms |
| Clear day | 5.45, 5.44, 5.45 ms | 6.4 to 6.5 ms | 10.2 ms | 13.5, 16.2, 14.6 ms |
| Clear day before C1 | 5.40 ms | 6.4 ms | 10.0 ms | 14.5 ms |

With the new snow behind the ships, in the lead session's check afterwards: storm 6.38, 6.48 and 6.46 ms, longest frame 13.6, 15.3 and 14.9 ms; clear day 5.42 ms, 14.5 ms; Utopia in heavy snow 3.81 ms, 14.2 ms. No errors or warnings in the logs of all three.

So the new picture costs about nothing. One of the three storm races had a single frame of 18.7 ms, which is above the goal. A first round isn't in the table, because another Godot was running then (storm 6.61 ms now and 6.76 ms before, longest frame 19.9 and 19.3 ms; clear day 5.50 and 5.47 ms).

**Checked.**

- Clear day (16 pictures) and Utopia in heavy snow (9 pictures), before and after: the same in every pixel, but for one to three pixels by 1 of 255 in a few of them. The old version does that between two runs of its own too. In one run one clear-day picture (6,300 m) had 930 pixels that differed, nearly all by a few steps at most; the next run was the same as before again.
- Amount of blown snow: how much brighter the veils make the upper part of the picture, over 13 views from the road: 10.4 of 255 before, 10.5 now. The brightest spots are a little less bright than before.
- Average brightness of 20 pictures in five groups, before and after: no group changed by more than 3 of 255.
- Plumes: of 36 places all round the lap, with the gust rising or falling, they change more than 2 % of the picture at 14: the start and finish straight, 600 to 800 m, 2,200 m, 3,200 m, 3,800 to 4,000 m, and 5,800 to 7,000 m.
- Clear day, storm, clear day without leaving the level: light, sky, far mountains, sea and floes come back. Longest frame after the change 16.9 ms.
- `check_clearance.gd`: 729 meshes, 0 intrusions. It doesn't know the plumes; `make_plumes.py` checks those itself.
- Two storm races with a log file, one of them with everything in its final state: no errors, no warnings.
- The snow on the road (`snow_ring.gd`): PASS, least 90 % of the average.
- The waves and their map weren't touched, so the wave checks weren't run again.

**Known faults.**

- In some strong gusts a sheet straight ahead looks like a round puff of cotton for a moment (seen at 1,130 m).
- In the strongest gusts haze hides the far ridges, so their plumes only show while a gust rises or falls.
- A plume seen from behind its crest can look more like a small cloud than like something torn off (200 m and 3,800 m).
- The storm light on the mountains is a small change: most of the time they are deep in haze.
- Spray in front of snowy slopes is still white on white.

**Not tested.** Other graphics settings, the close and nose views, the cameras after the finish, an exported build, a PC slower than an RTX 3080, a person driving it.

**For C2.** `EnvironmentState.gust` (0 to 1) is what the snow, the haze and the plumes follow, so wind sounds can follow it too. Plumes aren't worth a sound of their own.

### Phase C2: the sound

Wind, surf and single waves, only in the storm. `drop_storm.gd` makes one `DropStormSound` (`land/sea/drop_storm_sound.gd`) together with the sea. Nothing else in the game knows about it.

**Wind.** Four loops: a low roar (`wind_body`), a howl, a whistle and the hiss of snow. Each follows `EnvironmentState.gust` in its own way, and each gets slowly louder, fainter, higher and lower on its own. They are 15 to 31 s long and start at a random place, so the whole doesn't repeat. The whistle only comes in gusts. Roar and hiss grow by 1.5 and 4 dB with the player's speed.

**Surf.** `surf_far` is the rumble and `surf_near` the breaking water. How loud both are comes from the shore around the ears, piece by piece, and the near one comes from where most of it is.

**Waves that hit.** When a wave comes to a cliff or to the road's wall, how high it throws and when its water clears the wall is worked out with the same formulas as in `drop_storm_burst.gdshader`. **Change one, change both.** The sound is planned about a second ahead. From 45 m on, sound takes its time (340 m/s). Of hits that come close together only the loudest is heard, at most 8 at once. Further than 260 m there's only a boom.

**When it starts and stops.** It fades in for 3 s with the level, and out for 2 to 2.5 s when the weather changes. It stops with the pause menu like the ships' sounds, and goes on through the finish and the results. With a restart or the way back to the menu the level goes at once, and its sound with it, like all others.

**How to change it.**

- All of the storm: the volume of the channel **Storm** in the audio panel (`default_bus_layout.tres`). It runs through SFX, so the player's "Sound effects" setting turns it down too.
- One part: the constants at the top of `drop_storm_sound.gd`, in dB: `BODY`, `HOWL`, `WHISTLE`, `SNOW` (in a lull, in a full gust), `SURF_FAR`, `SURF_NEAR`, `NEAR` and `FAR` (the hits).
- The sounds themselves: `python tools/the_drop/make_storm_sounds.py` makes all 14 files (4.2 MB) from noise, `--check DIR` measures and draws them. Nothing was recorded or downloaded. A new loop file needs `loop` switched on in its import settings. The single hits are .wav on purpose: starting an .ogg takes 0.6 ms, a .wav next to nothing.
- After `bake_storm_sea.gd`, or a change of `UNEVEN` in `drop_storm.gd`: `godot --headless --path . -s res://tools/the_drop/bake_storm_shore.gd`, and the same with `-- check`.

**How loud** (one lap with 8 ships, all volumes at their defaults, LUFS):

| | Storm | Engines | Music, with three songs |
|---|---|---|---|
| Lull, up on the land | -39 | -35 | -25 to -27 |
| Gust | -34 | -35 | -25 to -27 |
| Strongest gust | -30 | -36 | -26 to -28 |
| Foot of the drop, 3 s | -25 | -28 | -25 to -33 |
| Loudest second there | -23.5 | -30.5 | -26 to -33 |

- Master peaks where two ships touch at the top of the drop: -0.3, +0.1 and +0.25 dB with three songs, the last two for a single sample. Without the storm's sound it's -0.3, +0.1 and +0.2 dB, so that was there before. At the foot of the drop Master peaks at -6.7 to -8.5 dB, and the Storm channel alone never above -11 dB.
- Contacts, countdown and other effects are at least 11 dB over the storm at their loud moments.
- Wind and gust go together: 0.87 to 0.89 (1 would be perfect), 8 dB between lull and gust.

**In step with the picture.** Measured in a film of the game with a still camera at the foot of the drop, where only a few places threw very bright water. At the road's wall the water came into view within about 0.1 s of the moment worked out for it in 16 of 18 bursts, and the sound, where it stood clear of the others, came 0.07 s early to 0.07 s late in 11 of 13. Two weak bursts that hardly clear the wall were seen 0.17 and 0.37 s after their sound. On a cliff 4 of 4 came within 0.03 s, apart from the way through the air.

**Files.** Peaks -2.5 to -15 dB, no clipping, DC offset below 0.0002. Seams of the loops, measured in what Godot plays: no gap, and no sharper than other moments of the same loop.

**Costs.** Races of 62 s with 8 ships, each flown twice from the same random start: with the sound, and with the code from before this phase (1920x1080, shadows, RTX 3080, every frame measured):

| Random start | Average with, before | 99 % under, with and before | Longest with, before | GPU with, before |
|---|---|---|---|---|
| 13 | 8.45, 8.42 ms | 17.2, 17.0 ms | 27.1, 22.1 ms | 7.11, 7.11 ms |
| 21 | 7.91, 7.87 ms | 13.2, 13.1 ms | 15.2, 16.4 ms | 6.50, 6.50 ms |
| 22 | 9.04, 9.01 ms | 17.0, 17.0 ms | 26.2, 23.0 ms | 7.98, 8.00 ms |
| 23 | 8.38, 8.33 ms | 16.5, 16.5 ms | 25.5, 26.7 ms | 7.04, 7.05 ms |

So the sound costs about 0.04 ms. The table also shows something that was there before: **how a storm race goes decides how long its frames are.** When ships bunch up after the start, single frames take 15 ms on the GPU. `race_bench` starts at random each time, so single storm races can't be compared with each other: eight with the sound had 6.3 to 7.0 ms GPU and a longest frame of 14.4 to 24.1 ms, six without it 6.5 ms and 14.0 to 15.1 ms. To judge a change, give both races the same `seed()`. Clear day 5.52 ms GPU, longest 14.9 ms; Utopia in heavy snow 3.81 ms, 13.5 ms.

**Checked.**

- Clear day and Utopia in heavy snow, one lap each with and without this phase: effects and engines are the same in every sample, no player uses the Storm channel, and it's silent. Only the song differs, which is picked at random each time.
- The race itself: the player's ship, driven by the AI, flies exactly the same way with and without the storm's sound (same random start, 3,794 frames).
- Pause, going on, restart, finish, results, back to the menu, clear day after a storm, storm during a race and back, back and forth quickly, leaving while it fades: no sound and no node of it left over each time, no errors. In the pause its players and the sea's clock stand still and go on from there.
- `check_clearance.gd`, `check_forest.gd`, `check_dressing.gd`, `snow_ring.gd` and both wave checks (storm and clear day): all pass, 0 intrusions. None of them can see sound; they only show that nothing else changed.
- Races on the clear day, in the storm and on Utopia with a log file: 0 errors, 0 warnings.

**Known faults.**

- Nobody has listened to it yet. Everything above is measured or read from spectrograms. Whether the howl sounds cold and the hits sound like water is for a person to say.
- In strong gusts the storm is louder than the engines, by 2 to 6 dB. Most of that is below 500 Hz, where the engines have little, but between 500 and 2,000 Hz it's also 3 to 6 dB over them. The music stays in front. At the foot of the drop the storm is louder than both for about 2 s, on purpose.
- The hits there come every third of a second and run into each other: more one big roar that swells than waves one could count.
- Sound and picture can be further apart for low bursts that barely clear the wall (see above).
- If the weather changes to storm during a race, which the game doesn't do, there's one long frame (about 0.35 s). Most of it is the sea; the sound's own part is 30 to 80 ms. Changing back to the clear day took 20 to 30 ms at most in four tries, and 221 ms once; why is not known.

**Not tested.** Headphones or speakers of any kind, the "night" and other loudness ranges and mono in the audio settings, the close and nose views, an exported build, a slower PC, a person driving.
