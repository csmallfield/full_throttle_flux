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
| A | First look: sky, snow and sea together, good enough to judge the mood | running |
| B | After the user has seen it: finish sea, shore, ice, spray at the road | |
| C | Finish sky, snow, light and land; speed; all checks; how a player chooses the weather | |

Open for the user: a player can't choose a weather today, only the debug overlay can. A "Weather" row on the track page would be a change to the menu they designed.

## Notes from each phase
