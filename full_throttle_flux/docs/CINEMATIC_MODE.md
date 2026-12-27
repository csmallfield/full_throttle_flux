# Cinematic mode

When the player finishes a race, a time trial or an endless session, an AI takes
over the ship. The player's own view stays for 2 seconds, then
`CinematicDirector` (`scripts/cinematic/cinematic_director.gd`) films behind the
results. "Watch" on the results hides the menus:

| Key | Pad | |
|---|---|---|
| the view key | Y | Next camera |
| left / right | LB / RB | Other ship (race) |
| Esc, left mouse button | B | Back to the results |

The rules for the cuts are at the top of the director, and the list of cameras
with how often and how long each may run is `SHOTS`. The cameras themselves are
those of `CinematicCameraRig` (also on F9). Nothing of this exists before the
finish, so it costs nothing during a race.

## Which cameras work where

Most scenery has no collision, so the game can't tell at run time whether a
building is in the way. A tool finds out in advance and saves the answer per track
in `resources/track_cameras/<track id>.tres`:

- spots for fixed cameras beside the track, and the stretch of the lap each sees,
- for the cameras that fly along: how well each sees the ship, every 10 m,
- for the cameras planted for each shot (crane, crossing, roadside, whip): how long
  they keep the ship in view when the shot starts there, every 50 m.

A track without this file works too, but gets no fixed cameras, and its views may
be blocked by scenery now and then.

**Run it again after changing a track or its scenery** (about 5 minutes, needs a
window). A lap of another length is noticed and the old file is ignored with a
warning; changed scenery is not noticed.

```
set TC_TRACK=test_circuit_5_live
set TC_SHOTS=D:/somewhere/spots
Godot --path . --fixed-fps 60 --disable-vsync -s res://tools/dev/track_camera_baker_boot.gd
```

`TC_SHOTS` saves three pictures from every spot. Look at them, then take out the
bad ones by number:

```
set TC_DROP=5,9
Godot --path . --headless -s res://tools/dev/track_camera_baker_boot.gd
```

The numbers move up after that, so drop all bad ones in one go. `TC_KEEP=1` keeps
the spots and only measures the other cameras again, for example after changing
those in `CinematicCameraRig`.

Dropped by hand in the current files: Swoopy 5, 9, 15; Fork Lab 3, 5, 8.
