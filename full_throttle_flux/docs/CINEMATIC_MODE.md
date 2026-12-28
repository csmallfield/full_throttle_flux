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
with how often and how long each may run is `SHOTS`. There are three kinds:

- **on the hull**: cockpit, bumper, flank, tail and the fisheyes. Never two in a row.
- **riding** along with the ship: front, side, drone, orbit, overtake, heli and so on.
- **spectators**, which have a place of their own on the track: tripods ("fixed"),
  handheld, crane, crossing, roadkill, kamikaze and whip.

The director aims for spectators 60% of the time (`SPECTATOR_SHARE`); depending on the
track they get 40 to 60%, more than half of the shots. Their places are few, so
the director looks ahead: it picks the next one, and holds the shot on screen until
the ship gets there. A camera counts for more the longer it has not been used.

The cameras themselves are those of `CinematicCameraRig` (also on F9). Their lenses
are fixed there; the player's field of view setting is not used. Nothing of this
exists before the finish, so it costs nothing during a race.

## Staying out of walls

Most scenery has no collision, so the game can't tell at run time whether a
building is in the way. A tool finds out in advance and saves the answer per track
in `resources/track_cameras/<track id>.tres`:

- `room`: the free space left, right and above the road, every 5 m. The riding
  cameras stay inside it: a camera that has no room to the side comes closer or goes
  higher instead of through the wall. A ray from the ship catches what is left.
- `road`: the height of the surface, which can be many metres off the centre line.
- `seen`: how well each riding camera sees the ship, every 10 m. The director ends a
  shot before a long blocked stretch.
- the tripod spots, and the stretch of the lap each sees,
- `takes`: the places for all other spectators, checked against the scenery along
  their whole path and spread over the lap. A take moves with the ship's progress and
  not with time, so a kamikaze meets a fast and a slow ship at the same place.
  The way comes from `TrackSplineHelper.smooth_distance()`. `world_to_spline_offset()`
  moves in steps of about 15 m, which made these cameras stutter; the AI still uses it.
  Kamikaze also glides over bumps and kerbs instead of following each one.

A track without this file works too, but gets only the spectators that can plant
themselves (crane, crossing, roadkill, whip), and its views may be blocked by scenery
now and then.

**Run it again after changing a track or its scenery** (5 to 10 minutes, needs a
window). A lap of another length is noticed and the old file is ignored with a
warning; changed scenery is not noticed.

```
set TC_TRACK=test_circuit_5_live
set TC_SHOTS=D:/somewhere/spots
Godot --path . --fixed-fps 60 --disable-vsync -s res://tools/dev/track_camera_baker_boot.gd
```

`TC_SHOTS` saves three pictures from every spot and take. Look at them, then take out the
bad ones by number:

```
set TC_DROP=5,9,t12
Godot --path . --headless -s res://tools/dev/track_camera_baker_boot.gd
```

"5" is a spot, "t12" a take. The numbers move up after that, so drop all bad ones in
one go. `TC_KEEP=1` keeps the spots and takes and only measures the rest again, for
example after changing a riding camera in `CinematicCameraRig`.

Dropped by hand from the current files: Utopia 10, t27; Swoopy 5, 7, t40; Hairpin Alley
t11; Fork Lab 2, 10.

## Music

The song that plays at the finish plays to its end (`MusicPlaylistManager.finish_song()`),
then it is silent. A new race or the menu starts its own music.
