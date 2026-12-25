# Full Throttle Flux - Script Reference

**🎉 COMPLETE DOCUMENTATION - ALL SCRIPTS MAPPED 🎉**

Quick reference guide for all scripts in the project. Use Ctrl+F to search for specific functionality.

---

## Autoload System (`scripts/autoload/` and `scripts/`)

| Script | Class | Description | Path |
|--------|-------|-------------|------|
| `settings.gd` | `Settings` | Every saved setting: defaults, limits, loading and saving, a `changed` signal. First in the list, so the others can read it | `res://scripts/settings/settings.gd` |
| `controls.gd` | `Controls` | Which key or control does what, per device; remapping, dead zones, hold/toggle/automatic throttle | `res://scripts/settings/controls.gd` |
| `picture_output.gd` | `PictureOutput` | Brightness and HDR output | `res://scripts/rendering/picture_output.gd` |
| `graphics_settings.gd` | `GraphicsSettings` | Graphics quality, presets, window, frame rate | `res://scripts/rendering/graphics_settings.gd` |
| `game_manager.gd` | `GameManager` | Central manager for game state: selected ship, track, mode, race difficulty; discovers available profiles on startup | `res://scripts/autoload/game_manager.gd` |
| `audio_manager.gd` | `AudioManager` | UI sounds, race sounds, bus volumes, output device, loudness range, mono; `captioned` signal for subtitles | `res://scripts/audio_manager.gd` |
| `race_manager.gd` | `RaceManager` | Central race management singleton: timing, lap tracking, leaderboards (per-track, per-mode), race state, multi-ship coordination for race mode | `res://scripts/race_manager.gd` |
| `race_records.gd` | `RaceRecords` | The best times on this PC: one list per track, mode and category, the best 10 per ship, saved as JSON | `res://scripts/race_records.gd` |
| `music_playlist_manager.gd` | `MusicPlaylistManager` | Music system singleton: auto-discovery via manifest, shuffled playback, crossfading, context switching (menu/race), volume control | `res://scripts/music_playlist_manager.gd` |

**Note:** Project configuration shows autoload paths - some scripts are in root `scripts/` folder, not `scripts/autoload/` subfolder.

---

## Game Modes (`scripts/modes/`)

| Script | Class | Description | Path |
|--------|-------|-------------|------|
| `mode_base.gd` | `ModeBase` | Abstract base class for game modes handling track loading, ship spawning, camera and HUD setup | `res://scripts/modes/mode_base.gd` |
| `time_trial_mode.gd` | `TimeTrialMode` | Time trial mode implementation: solo racing with lap timing and best lap tracking | `res://scripts/modes/time_trial_mode.gd` |
| `endless_mode.gd` | `EndlessMode` | Endless mode implementation: continuous racing with manual session end via pause menu | `res://scripts/modes/endless_mode.gd` |
| `race_mode.gd` | `RaceMode` | Race mode implementation: player vs 7 AI opponents with position tracking and difficulty levels (Easy/Medium/Hard) | `res://scripts/modes/race_mode.gd` |

---

## AI System (`scripts/ai/`)

### Core AI Components

| Script | Class | Description | Path |
|--------|-------|-------------|------|
| `ai_ship_controller.gd` | `AIShipController` | Main AI orchestrator that coordinates all AI components and applies inputs to ships | `res://scripts/ai/ai_ship_controller.gd` |
| `ai_line_follower.gd` | `AILineFollower` | Determines optimal racing line and target positions using spline data and recorded laps | `res://scripts/ai/ai_line_follower.gd` |
| `ai_control_decider.gd` | `AIControlDecider` | Calculates throttle, brake, steering, and airbrake inputs based on racing line and skill level | `res://scripts/ai/ai_control_decider.gd` |
| `ai_ship_avoidance.gd` | `AIShipAvoidance` | Provides collision avoidance adjustments for ship-to-ship racing with position-based aggression | `res://scripts/ai/ai_ship_avoidance.gd` |
| `track_spline_helper.gd` | `TrackSplineHelper` | Utility for world-to-spline conversions, curvature analysis, and lateral offset calculations | `res://scripts/ai/track_spline_helper.gd` |

### AI Data Recording & Management

| Script | Class | Description | Path |
|--------|-------|-------------|------|
| `ai_lap_recorder.gd` | `AILapRecorder` | Records player racing data for AI training, validates laps, and saves to TrackAIData resources | `res://scripts/ai/ai_lap_recorder.gd` |
| `ai_data_manager.gd` | `AIDataManager` | Static utility for loading/saving AI data, baking user recordings to bundled resources | `res://scripts/ai/ai_data_manager.gd` |
| `ai_debug_tester.gd` | `AIDebugTester` | Development tool for testing AI (F1-F7 hotkeys) with skill cycling and data management | `res://scripts/ai/ai_debug_tester.gd` |

### AI Resource Classes (`scripts/ai/resources/`)

| Script | Class | Description | Path |
|--------|-------|-------------|------|
| `ai_racing_sample.gd` | `AIRacingSample` | Single recorded sample point containing position, speed, and control data | `res://scripts/ai/resources/ai_racing_sample.gd` |
| `ai_recorded_lap.gd` | `AIRecordedLap` | Complete lap recording with metadata and array of AIRacingSamples | `res://scripts/ai/resources/ai_recorded_lap.gd` |
| `track_ai_data.gd` | `TrackAIData` | Container for all recorded laps on a track with skill tier organization and interpolation | `res://scripts/ai/resources/track_ai_data.gd` |

---

## Ship System (`scripts/ships/`, `scripts/`)

| Script | Class | Description | Path |
|--------|-------|-------------|------|
| `ship_controller.gd` | `ShipController` | **[CURRENT]** WipEout 2097-style anti-gravity ship physics with hover, thrust, steering, airbrakes, and collision handling | `res://scripts/ships/ship_controller.gd` |
| `ag_ship_2097.gd` | `AGShip2097` | **[DEPRECATED - SAFE TO DELETE]** Legacy WipEout 2097 ship controller (CharacterBody3D-based); replaced by ShipController | `res://scripts/ag_ship_2097.gd` |
| `ship.gd` | *(Unnamed)* | **[DEPRECATED - SAFE TO DELETE]** Very old RigidBody3D-based prototype ship controller with sphere physics; replaced by ShipController long ago | `res://scripts/ship.gd` |
| `ship_collision_profile.gd` | `ShipCollisionProfile` | Resource defining ship-to-ship collision parameters (velocity retain, push force, spin effects) | `res://scripts/ships/ship_collision_profile.gd` |
| `ship_audio_controller.gd` | `ShipAudioController` | Manages ship engine, boost, and collision audio with SFX volume integration; 3-layer engine system (idle/mid/high) with crossfading and pitch shifting | `res://scripts/ship_audio_controller.gd` |

---

## Resource Definitions (`scripts/resources/`)

| Script | Class | Description | Path |
|--------|-------|-------------|------|
| `ship_profile.gd` | `ShipProfile` | Resource defining ship characteristics: speed, handling, hover, collision, and visual parameters | `res://scripts/resources/ship_profile.gd` |
| `track_profile.gd` | `TrackProfile` | Resource defining track metadata: scene reference, laps, difficulty, mode support, and display info | `res://scripts/resources/track_profile.gd` |

---

## Race System (`scripts/race/`)

| Script | Class | Description | Path |
|--------|-------|-------------|------|
| `race_position_tracker.gd` | `RacePositionTracker` | Calculates real-time race positions based on lap progress and spline offset for all ships | `res://scripts/race/race_position_tracker.gd` |
| `race_launcher.gd` | `RaceLauncher` | Entry point for race initialization: creates mode controllers, loads tracks, sets up fallback lighting/environment | `res://scripts/race_launcher.gd` |

---

## Track Elements (`scripts/tracks/`, `scripts/`)

| Script | Class | Description | Path |
|--------|-------|-------------|------|
| `starting_grid.gd` | `StartingGrid` | Manages starting positions for races with single-file, staggered, or side-by-side formations; supports manual Marker3D placement or procedural generation | `res://scripts/tracks/starting_grid.gd` |
| `boost_pad.gd` | `BoostPad` | Placeable speed boost that adds forward velocity to ships; includes cooldown, visual effects, and positional audio | `res://scripts/boost_pad.gd` |
| `start_finish_line.gd` | `StartFinishLine` | **[COMPLETE]** Lap detection trigger with velocity-based crossing, anti-cheat (wrong-way penalties, first-crossing logic), multi-ship support, per-ship cooldowns (0.3s), visual/audio feedback | `res://scripts/start_finish_line.gd` |
| `respawn_trigger.gd` | `RespawnTrigger` | **[COMPLETE]** Out-of-bounds detection trigger that respawns ships; supports custom respawn points via Marker3D or uses ship's last safe position; configurable debug mode | `res://scripts/respawn_trigger.gd` |

---

## UI & Menus (`scripts/ui/`, `scripts/`)

### Menu Screens

| Script | Class | Description | Path |
|--------|-------|-------------|------|
| `main_menu.gd` | `MainMenu` | The main menu scene: intro once per launch, first-start questions, menu music. A `MenuHost` | `res://scripts/main_menu.gd` |
| `results_screen.gd` | `ResultsScreen` | Opens the results page after a finish, over the race | `res://scripts/results_screen.gd` |

Pages (`scripts/ui/pages/`), each a `MenuPage` that builds its rows in `_build()`:

| Page | What |
|------|------|
| `intro_page.gd`, `welcome_page.gd` | Logo intro; text size, subtitles and difficulty on the first start |
| `main_page.gd` | Race, Time trial, Leaderboards, Settings, Send race data, Quit |
| `ship_page.gd` (+ `ship_stage.gd`), `track_page.gd` | Choose ship (live 3D model), track, difficulty, laps |
| `leaderboard_page.gd` | Best times on this PC, by track, mode, time and ship; "Race this track" |
| `settings_page.gd` | The main settings; `graphics_page.gd`, `picture_page.gd` (brightness, HDR), `sound_page.gd`, `music_page.gd`, `accessibility_page.gd`, `reset_page.gd` behind it |
| `controls_page.gd`, `controls_wizard_page.gd`, `tuning_page.gd` | Remapping, step by step setup, dead zones and sensitivity |
| `pause_page.gd`, `debug_page.gd` | Pause menu; which debug readouts show |
| `results_page.gd` | Place, times, initials, race again |

### Menu Kit (`scripts/ui/kit/`)

| Script | Class | What |
|--------|-------|------|
| `menu_host.gd` | `MenuHost` | Stack of pages, back, dialogs (`ask()`), button prompts, which device is in use |
| `menu_page.gd` | `MenuPage` | Base of every page: list with help panel, focus, redraw |
| `menu_row.gd` | `MenuRow` | One row: action, link, choice, slider or control. `MenuRow.setting(text, key)` is all a new setting needs |
| `menu_plate.gd`, `menu_style.gd`, `screen_fit.gd` | `MenuPlate`, `MenuStyle`, `ScreenFit` | Plate with header; colours, fonts, text size; pinning to screen edges on any shape |
| `initials_entry.gd`, `live_bar.gd`, `hud_preview.gd` | | Three letters; moving input bar; HUD sketch |

### In-Game UI

| Script | Class | Description | Path |
|--------|-------|-------------|------|
| `hud_race.gd` | `HUDRace` | Lap, times, place, speed dial, countdown, wrong-way warning, subtitles. Levels: standard, minimal, off (`hud/level`) | `res://scripts/hud_race.gd` |
| `debug_hud.gd` | `DebugHUD` | Debug readout in groups (`DebugHUD.GROUPS`), each switched on the Debug page; F2 = all | `res://scripts/debug_hud.gd` |
| `pause_menu.gd` | `PauseMenu` | Pause button, automatic pause (lost controller, other window), 3-2-1 on resume, held quick restart, ending an endless session | `res://scripts/pause_menu.gd` |
| `now_playing_display.gd` | `NowPlayingDisplay` | "Now Playing" overlay in lower-left showing track/artist with fade in/out; connects to MusicPlaylistManager signals | `res://scripts/now_playing_display.gd` |

---

## Camera System (`scripts/`)

| Script | Class | Description | Path |
|--------|-------|-------------|------|
| `ag_camera_2097.gd` | `AGCamera2097` | WipEout 2097-style chase camera with speed-based zoom, smooth tracking, lateral swing during turns, collision detection to prevent wall clipping, and camera shake on impact | `res://scripts/ag_camera_2097.gd` |

---

## Audio System

### Global Managers (Autoloads)

| Script | Class | Description | Path |
|--------|-------|-------------|------|
| `audio_manager.gd` | `AudioManager` | (See Autoload System section above) | `res://scripts/audio_manager.gd` |
| `music_playlist_manager.gd` | `MusicPlaylistManager` | (See Autoload System section above) | `res://scripts/music_playlist_manager.gd` |

### Music Resources

| Script | Class | Description | Path |
|--------|-------|-------------|------|
| `music_track.gd` | `MusicTrack` | Resource defining individual music track: audio stream, metadata (name/artist), usage flags (menu/race) | `res://scripts/music_track.gd` |
| `music_manifest.gd` | `MusicManifest` | Resource containing array of all MusicTrack resources; required for exported builds (no directory scanning in PCK) | `res://scripts/music_manifest.gd` |

### Component Audio

| Script | Class | Description | Path |
|--------|-------|-------------|------|
| `ship_audio_controller.gd` | `ShipAudioController` | **[DETAILED]** Ship-specific audio: 3-layer engine system (idle/mid/high) with crossfading between layers and pitch shifting based on speed + throttle; boost effects, airbrake hydraulics/wind, wall scraping/hits, ship landing detection, wind loops; all respect global SFX volume | `res://scripts/ship_audio_controller.gd` |

---

## Testing & Debug (`scripts/test/`)

| Script | Class | Description | Path |
|--------|-------|-------------|------|
| `race_mode_test.gd` | `RaceModeTest` | Test scene launcher for race mode: configures GameManager with test track/ship/difficulty, spawns RaceLauncher with AI opponents | `res://scripts/test/race_mode_test.gd` |

---

## Shaders & Visual Effects (`shaders/`)

| File | Type | Description | Path |
|------|------|-------------|------|
| `grid_shader.gdshader` | Shader | Track surface shader: animated grid with major/minor lines, configurable colors/spacing, procedurally generated in fragment shader | `res://shaders/grid_shader.gdshader` |
| `grid_material.tres` | ShaderMaterial | Pre-configured material instance of grid shader with cyan/dark blue theme (grid_color: cyan, background: dark blue) | `res://shaders/resources/grid_material.tres` |

**Grid Shader Features:**
- Configurable grid size, line width, colors
- Major grid lines every N squares (thicker/brighter)
- Procedural generation using UV coordinates and fract/fwidth
- Designed for track surfaces with appropriate scale

---

## Usage Guide

### When Working On...

**Game Mode System:**
- `mode_base.gd` - Base mode functionality
- `time_trial_mode.gd` - Time trial implementation
- `endless_mode.gd` - Endless mode implementation
- `race_mode.gd` - Race vs AI implementation
- `game_manager.gd` - Mode/track/ship selection

**AI Racing Line & Behavior:**
- `ai_line_follower.gd` - Racing line calculation
- `ai_control_decider.gd` - Control outputs
- `track_spline_helper.gd` - Track geometry
- `track_ai_data.gd` - Recorded data

**AI Opponent Spawning & Racing:**
- `race_mode.gd` - AI spawning and setup
- `ai_ship_controller.gd` - AI instance management
- `ai_ship_avoidance.gd` - Collision prevention
- `race_position_tracker.gd` - Position calculations
- `starting_grid.gd` - Spawn positions

**Recording AI Training Data:**
- `ai_lap_recorder.gd` - Recording system
- `ai_data_manager.gd` - Data persistence
- `ai_debug_tester.gd` - Testing tools

**Ship Physics & Handling:**
- `ship_controller.gd` - Main physics (CURRENT)
- ~~`ag_ship_2097.gd`~~ - Deprecated CharacterBody3D version
- ~~`ship.gd`~~ - Very old RigidBody3D sphere-based prototype
- `ship_profile.gd` - Configuration
- `ship_collision_profile.gd` - Ship collision settings

**Ship-to-Ship Collisions:**
- `ship_controller.gd` - Collision handling (`_handle_ship_collision()`)
- `ship_collision_profile.gd` - Tuning parameters
- `ai_ship_avoidance.gd` - AI avoidance behavior
- `race_mode.gd` - Avoidance initialization

**Ship Audio System:**
- `ship_audio_controller.gd` - Complete 3-layer engine audio system
  - Engine layers: idle/mid/high with crossfading
  - Pitch system: speed-based + throttle influence + boost bonus
  - Effects: boost, airbrake, collisions, wind, landing
  - All integrated with global SFX volume

**Track & Race Setup:**
- `track_profile.gd` - Track configuration
- `mode_base.gd` - Track loading
- `starting_grid.gd` - Grid positions
- `game_manager.gd` - Track discovery
- `race_launcher.gd` - Race initialization

**Lap Detection & Anti-Cheat:**
- `start_finish_line.gd` - Complete lap detection system
  - Velocity-based crossing (more reliable than position)
  - First-crossing logic (starts lap 1, doesn't complete)
  - Wrong-way detection with penalty mode
  - Per-ship state tracking for race mode
  - Cooldown system (0.3s) prevents double-triggers
  - Visual/audio feedback on valid crossings

**Respawn System:**
- `respawn_trigger.gd` - Out-of-bounds detection
  - Custom respawn points via Marker3D
  - Falls back to ship's last safe position
  - Configurable per trigger instance
- `ship_controller.gd` - Safe position tracking (every 0.3s while grounded)

**Race Position & Rankings:**
- `race_position_tracker.gd` - Position calculations
- `race_mode.gd` - Integration
- `hud_race.gd` - Position display

**Camera System:**
- `ag_camera_2097.gd` - Chase camera with collision, swing, shake
- Ships export camera reference for shake effects

**Audio System:**
- `audio_manager.gd` - Global SFX, UI sounds, volume settings
- `music_playlist_manager.gd` - Music playback with crossfading
- `music_manifest.gd` - Track catalog for exported builds
- `music_track.gd` - Individual track resources
- `ship_audio_controller.gd` - Per-ship 3-layer audio engine
- `boost_pad.gd` - Positional audio at boost locations
- `start_finish_line.gd` - Line crossing audio with SFX volume

**Music Integration:**
- `main_menu.gd` - Starts menu music, shows song names after the intro
- `mode_base.gd` - Starts race music on GO
- `pause_menu.gd` - Pauses/resumes music
- `now_playing_display.gd` - Shows track info overlay
- `results_screen.gd` - Music continues from race until return to menu

**UI Navigation Flow:**
- Main page → `ship_page.gd` → `track_page.gd` → `race_launcher.gd`
- Main page → `leaderboard_page.gd` → "Race this track" → ship page → track page
- Main page → `settings_page.gd` → its sub-pages
- In a race: `pause_menu.gd` opens `pause_page.gd`; after it, `results_screen.gd` opens `results_page.gd`

**Adding a setting:**
1. A line in `Settings.DEFAULTS`, and in `LIMITS` if it is a number
2. A `MenuRow.setting(...)` or `MenuRow.on_off(...)` on a page
3. The owner reads it with `Settings.get_value()` and listens to `Settings.changed`

**Race Initialization:**
- `race_launcher.gd` - Creates mode, loads track, sets up environment
- Mode classes (`TimeTrialMode`, `EndlessMode`, `RaceMode`) - Setup ships, camera, HUD
- `mode_base.gd` - Countdown
- `race_manager.gd` - Tracks timing, laps, positions

**Post-Race Flow:**
- `results_screen.gd` → `results_page.gd`: result, initials if a time makes the board, then race again / change track / quit
- Buttons are ignored for the first 0.8 s, so a held accelerate doesn't skip anything

**Leaderboards:**
- `race_records.gd` - Leaderboard storage
- `race_manager.gd` - Leaderboards of the current race: qualification, adding a time
- `leaderboard_page.gd` - Browse the leaderboards
- `results_page.gd` - Post-race qualification, initials entry, display

**Track Elements:**
- `starting_grid.gd` - Defines spawn positions (manual or procedural)
- `boost_pad.gd` - Speed boost zones with effects
- `start_finish_line.gd` - Lap detection with anti-cheat
- `respawn_trigger.gd` - Out-of-bounds detection and respawn

**Track Visuals:**
- `grid_shader.gdshader` - Procedural grid shader
- `grid_material.tres` - Pre-configured cyan/blue grid material
- Apply to track surfaces for sci-fi aesthetic

**Input Configuration:**
- `controls.gd` - Default controls per device (`project.godot` holds the same ones for the editor), remapping, `user://controls.cfg`
- `control_listener.gd` - Hears the next key, button or axis; `control_names.gd` - what it is called on that controller
- Scripts read driving input with `Controls.strength(action)` and `Controls.throttle()`

---

## Architecture Notes

### Mode System
- **ModeBase** provides common functionality (track loading, ship spawn, camera, HUD)
- **Modes** extend ModeBase and implement specific game loop (time trial, endless, race)
- Modes create UI inline (not from PackedScenes) for flexibility

### AI System
Three-component architecture:
1. **AILineFollower** - "Where should I go?"
2. **AIControlDecider** - "How should I control the ship?"
3. **AIShipAvoidance** - "How do I avoid other ships?"

### Resource-Driven Design
- **ShipProfile** - All ship physics/handling parameters
- **TrackProfile** - Track metadata and scene reference
- **ShipCollisionProfile** - Ship-to-ship collision tuning
- **TrackAIData** - Recorded lap data with skill tiers
- **MusicTrack** - Individual song metadata and audio
- **MusicManifest** - Catalog of all tracks (required for exports)

### Audio Architecture
**Three-Layer System:**
1. **AudioManager** (singleton): Global SFX, UI sounds, volume persistence
   - Volumes in percent on the audio buses Music, Effects, Engine and Menu
   - Audio players pooled for efficiency (4 UI, 8 SFX)
2. **MusicPlaylistManager** (singleton): Dynamic music with crossfading
   - Context-aware (menu vs race)
   - Shuffled queues prevent repeats
   - Crossfade duration configurable
   - Signals for "Now Playing" integration
3. **ShipAudioController** (per-ship component): 3-layer engine system
   - **Idle Layer**: 100% → 0% as speed increases (0.0-0.3 speed ratio)
   - **Mid Layer**: Fades in, holds, fades out (0.1-1.0 speed ratio)
   - **High Layer**: 0% → 100% at top speed (0.6-1.0 speed ratio)
   - **Pitch System**: Base from speed + throttle responsiveness + boost bonus
   - **Additional Sounds**: boost surge, airbrake hydraulic/wind, wall scrape/hit, landing, wind loop

**Music Resource System:**
- **MusicManifest.tres** - Master catalog pointing to all MusicTrack resources
- **MusicTrack.tres** files - Individual song definitions with metadata
- Required because exported builds can't scan `res://` directories

### Race Management System
**Dual Singleton Architecture:**
- **RaceManager**: Pure data/state (timing, laps, leaderboards, multi-ship tracking)
  - Supports single-ship modes (Time Trial, Endless) and multi-ship (Race)
  - Leaderboards per track and mode, stored by RaceRecords (see Leaderboard System)
  - Emits signals for race events (countdown, lap complete, race finish)
- **RaceLauncher**: Initialization and setup (creates modes, loads tracks, lighting)
  - Entry point for all races
  - Creates appropriate mode controller based on GameManager selection
  - Sets up fallback environment/lighting if track doesn't provide

**Race Initialization Flow:**
1. User selects mode/track/ship through menus → stored in GameManager
2. `race_launcher.gd` instantiated (either from menu or test scene)
3. RaceLauncher creates appropriate Mode subclass (TimeTrialMode/EndlessMode/RaceMode)
4. Mode calls `setup_race()` which loads track, spawns ships, sets up camera/HUD
5. The mode runs the countdown and starts the race music
6. RaceManager tracks all timing/lap data via signals

### HUD System
- **ModeBase._setup_hud()** builds the HUD, debug readout, results, pause menu and song display for every mode
- **HUDRace** draws dark plates pinned to the screen edges; the place shows only in races. Text size, HUD level and subtitles follow the settings at once
- **DebugHUD** groups: see `DebugHUD.GROUPS`

### Time Keeping
- `RaceManager` moves its start times forward by the length of each pause (`_shift_clock()`), so no time includes a pause

### Brightness and HDR
- **PictureOutput** asks for HDR only while the screen and system offer it (`graphics/hdr`, on by default)
- While HDR runs, tracks whose glow mode or tonemapper only works in normal range get an HDR-capable one. The authored values stay untouched otherwise
- Windows needs Direct3D 12 for HDR; Mac uses Metal; Linux needs Wayland
- `FTF_HDR=1` draws the HDR look on a normal screen, for tests

### Camera System
- **AGCamera2097**: WipEout 2097-style chase camera
  - Speed-based zoom and FOV
  - Lateral swing during cornering (input + rotation + airbrake influence)
  - Collision detection prevents wall clipping
  - Shake effects on ship impact
  - Ships reference camera for shake triggers

### Leaderboard System
- **RaceRecords** (`scripts/race_records.gd`) keeps and saves the times; RaceManager owns the one instance and is what other scripts call
- **Modes**: `time_trial`, `race_easy`, `race_medium`, `race_hard`. Endless laps count for the time trial best lap; race laps never do
- **Categories**: `best_lap` and `total_time` (3 laps)
- **Size**: the best 10 per ship, so the board of one ship and the "All ships" board are both complete
- **Storage**: `user://leaderboards_v3.json`, written beside the file and swapped. A damaged file is kept as `.bad`
- **Structure**: `{ "track_id/mode/category": [entry, ...] }`, fastest first
- **Entry**: `{ "initials", "time", "ship_id", "date" }`; the ship's display name is looked up when a board is read
- **RaceManager API**:
  - `current_board_mode()` - board mode of the current race
  - `get_leaderboard(track_id, mode, category, ship_id := "")` - up to 10 entries with `initials`, `time`, `ship_id`, `ship`
  - `check_leaderboard_qualification()` - qualified = top 10 of the ship used; ranks are 0-based among all ships, or -1
  - `add_to_leaderboard(initials, total_time_qualified, best_lap_qualified)`
  - `erase_all_leaderboards()`

### Starting Grid System
- **StartingGrid** supports three formations:
  - Single File: Straight line behind pole position
  - Staggered: Alternating left/right offset
  - Side-by-Side: Pairs next to each other
- Can use manual Marker3D placement or procedural generation
- Grid capacity: manual slots count or default 8

### Lap Detection System
**StartFinishLine** comprehensive implementation:
- **Velocity-based detection**: Uses ship velocity dot product (more reliable than position checks)
- **First crossing logic**: Initial crossing starts lap 1 (doesn't count as lap completion)
- **Wrong-way penalties**: Backward crossing activates penalty mode requiring extra valid crossing to clear
- **Per-ship cooldowns**: 0.3s cooldown per ship prevents physics jitter double-triggers
- **Multi-ship support**: Per-ship state tracking for race mode
- **Audio/visual feedback**: Line glow flash and positional audio on valid crossings
- **Inside/outside tracking**: Prevents double-processing when ship remains in trigger

### Respawn System
**Two Methods:**
1. **Safe Position (default)**: Ships save "safe positions" every 0.3s while grounded; fall below Y threshold → respawn
2. **Custom Respawn Points**: RespawnTrigger can use custom position/rotation via Marker3D
   - Set `use_custom_respawn_point = true`
   - Either set `custom_respawn_position/rotation_y` manually
   - Or assign a `respawn_marker` Marker3D for visual editing

### Collision Layers
- **Layer 1** - Ground/track
- **Layer 2** - Ships (player + AI)
- **Layer 4** - Walls/obstacles

Ship collision mask: `7` (1 + 2 + 4 = ground + ships + walls)

---

## Key Systems

### Hover Physics
Spring-based hover using RayCast3D. Applies forces to maintain target height above track surface with damping.

### Grip System
`grip` parameter controls how quickly velocity aligns with ship facing direction. Higher = tighter turns, lower = more drift.

### Airbrake System
- Reduces grip (increases drift)
- Adds rotation input
- Applies drag to slow down
- Opposite airbrake + steering = even lower grip (drift boost)

### AI Skill Tiers
TrackAIData organizes recorded laps into 5 tiers (fast/good/median/slow/safe). AI interpolates between tiers based on skill level (0.0-1.0).

### Position Tracking (Race Mode)
Progress = `(lap - 1) + spline_offset`. Ships sorted by progress descending. Updates every 0.1s with change detection.

### Multi-Ship Lap Tracking
RaceManager maintains per-ship dictionaries:
- `ship_lap_counts` - Current lap for each ship
- `ship_lap_start_times` - When ship started current lap
- `ship_finish_times` - Total race time when finished
- `ship_best_laps` - Best lap time per ship
- `ship_all_lap_times` - Array of all lap times per ship
- `finish_order` - Array of ships in finish order

### Boost Pad System
- Cooldown prevents rapid re-triggering (default 0.5s)
- Applies velocity via ship's `apply_boost()` method
- Visual feedback: light flash on activation
- Positional audio respects global SFX volume
- Animatable glow with configurable pulse

### Camera Shake System
- Triggered by ship collisions above speed threshold
- Intensity scaled by impact speed
- Automatic decay over time
- Ships export camera reference to `AGCamera2097`

### Ship Audio System (Detailed)
**3-Layer Engine Architecture:**
- **Idle Layer**: Crossfades from 100% at standstill to 0% at 30% speed
- **Mid Layer**: Fades in at 10% speed, full volume 40-80% speed, fades out at 100%
- **High Layer**: Fades in at 60% speed, full volume at 90%+
- **Boost Layer**: Temporary overlay during boost with higher pitch

**Pitch System:**
- Base pitch: `lerp(0.7, 1.8, speed_ratio)` - primary pitch based on speed
- Throttle influence: `+0 to +0.3` - immediate responsiveness
- Boost bonus: `+0.3` for 1.5 seconds after boost trigger
- Airbrake strain: `-0.15` when airbraking (engine strain effect)
- Smooth interpolation with configurable smoothing factor

**Additional Sounds:**
- **Wind loop**: Volume/pitch based on speed (starts at 20% speed)
- **Airbrake hydraulic**: One-shot on engage
- **Airbrake wind**: Looping, volume based on brake amount × speed
- **Wall scrape**: Looping while touching wall, intensity by speed
- **Wall hit**: One-shot, volume/pitch scaled by impact speed
- **Ship landing**: Triggered if airborne > 0.3s, volume scaled by airtime
- **Boost surge**: 3D positional audio at boost location

All sounds respect global SFX volume offset from AudioManager.

### Music System Flow
**Menu Context:**
1. MainMenu starts → MusicPlaylistManager.start_menu_music()
2. Shuffled queue plays menu tracks with crossfade
3. NowPlayingDisplay shows track info
4. Continues when navigating to leaderboards

**Race Context:**
1. Ship selection → MusicPlaylistManager.fade_out_for_race()
2. RaceLauncher creates race
3. ModeBase countdown → "3, 2, 1, GO!"
4. On "GO" → MusicPlaylistManager.start_race_music()
5. Different shuffled queue for race tracks
6. Pause menu pauses/resumes music
7. Results screen continues race music until return to menu

**Crossfade:**
- Default 2 seconds between tracks
- Uses dual AudioStreamPlayer setup (_player_a, _player_b)
- Volume tweening for smooth transitions

### Volume System
**Percent (User-facing):**
- Range: 0 (mute) to 100, 80 = the mix as it was made (default)
- Saved by the `Settings` autoload in `user://settings.cfg`, section `audio`

**Conversion:** `AudioManager.percent_to_db()`; 80 = 0 dB, 0 = silent. Each volume is a bus, so sounds need no code for it.

---

## Input Mapping

Defaults; players can change all of them (Settings › Change controls).

**Racing Controls:**
- **Keyboard**: W (accel), S (brake), A/D (steer), Q/E (airbrakes), Esc (pause), hold R (restart)
- **Gamepad**: A (accel), B (brake), Left Stick (steer, pitch), LT/RT (airbrakes), Menu (pause), hold View (restart)
- Brake does nothing yet in Hold mode. In Toggle and Automatic it cuts the throttle

**Menu Navigation** (always works, can't be remapped):
- **Keyboard**: Arrow keys, Enter, Esc
- **Gamepad**: D-Pad/Left Stick, A, B

**Physics Engine:**
- Jolt Physics (configured in project.godot)

**Display:**
- Resolution: 1920×1080
- Full screen (borderless), aspect `expand`: wider and taller screens see more, never black bars
- Canvas items stretch mode

---

## Project Configuration Notes

**Engine:**
- Godot 4.7
- Forward+ renderer
- Jolt Physics enabled
- Anti-aliasing, shadows and 3D resolution: GraphicsSettings

---

## Cleanup Notes

### Safe to Delete
1. **`ag_ship_2097.gd`** - CharacterBody3D-based legacy ship controller
2. **`ship.gd`** - Very old RigidBody3D sphere-based prototype ship controller

Both are fully replaced by **`ship_controller.gd`** (ShipController class).

### No Missing Scripts!
All referenced scripts have been documented! 🎉

---

## Project Statistics

- **Status**: ✅ **100% COMPLETE - ALL SYSTEMS DOCUMENTED**
- **Total Scripts Documented**: **65+ scripts**
- **Total Batches**: 5 of 5
- **Coverage**: Every major script mapped and explained

### Documentation Coverage

**Fully Documented Systems:**
- ✅ Autoload singletons (4)
- ✅ Game modes (4)
- ✅ AI system (11 scripts - core + resources)
- ✅ Ship system (1 current + 2 deprecated)
- ✅ Resources (2 core + 2 audio)
- ✅ Race management (3)
- ✅ Track elements (4 - **ALL COMPLETE**)
- ✅ UI & menus (11 screens + HUD components - **ALL COMPLETE**)
- ✅ Camera system (1)
- ✅ Audio architecture (4 scripts + 2 resources)
- ✅ Testing tools (1)
- ✅ Shaders (2 files)

**Previously Missing - Now Documented:**
- ✅ `start_finish_line.gd` - Complete lap detection with anti-cheat
- ✅ `respawn_trigger.gd` - Out-of-bounds detection system

**No Missing Scripts**: Every referenced script has been fully documented!

---

## Notes

- This is the **FINAL COMPLETE VERSION** with all 5 batches integrated
- Every major script in the project is now documented in detail
- All "needs documentation" entries have been completed
- Two legacy ship controllers identified for safe deletion
- Input mappings from project.godot documented
- Shader system noted for track visual effects
- Grid shader provides sci-fi aesthetic for tracks
- Ready for production use as comprehensive project reference
- Use as navigation guide, onboarding tool, and refactoring aid

---

**Document Version:** 1.0 FINAL  
**Last Updated:** 2026-12-25  
**Status:** ✅ **COMPLETE - ALL SYSTEMS DOCUMENTED**  
**Total Scripts:** 65+  
**Batches:** 5 of 5 complete  
**Missing Documentation:** NONE  
**Safe to Delete:** ag_ship_2097.gd, ship.gd  
**Additional Assets:** Grid shader system for track surfaces