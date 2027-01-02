# Exporting the game

The settings for all three platforms are in `export_presets.cfg` and appear in **Project > Export**. Change them there, not in the file, and commit the result.

| preset | for | output (in `builds/`, ignored by git) |
|---|---|---|
| Windows | 64-bit PCs, Direct3D 12 | `windows/FullThrottleFlux.exe` + `.pck` |
| Linux | 64-bit PCs, Vulkan | `linux/FullThrottleFlux.x86_64` + `.pck` |
| macOS | Apple silicon (macOS 13 or later) and Intel (macOS 11 or later) in one app | `macos/FullThrottleFlux.zip` |

## Once per machine

1. Use the Godot version the project uses (4.7.2 at the time of writing). The templates must match it exactly.
2. **Editor > Manage Export Templates > Download and Install** (about 1.3 GB).

## Every export

1. Pull, open the project and let the import finish.
2. **Project > Export**, pick a preset, **Export Project**.
3. **Export With Debug**: on for testers (F1 and the other debug keys work; on Windows, `FullThrottleFlux.console.exe` also shows messages and errors), off for a public build.
4. Send the whole output, not just the program: on Windows and Linux the `.pck` next to it is the game itself.

From the command line, in the project folder:

```
godot --path . --export-release Windows
godot --path . --export-release Linux
godot --headless --path . --export-release macOS
```

`--export-debug` makes the debug version. Close the editor first.

Windows and Linux go without `--headless`: their presets prepare the shaders while exporting (**Shader Baker**), and that needs a window. It is off for macOS, where it only works on a Mac and is not tested. Without it nothing fails, but on a computer that has never run the game the first race takes about 20 seconds longer to open.

An export from the command line can shuffle lines in `project.godot`. Undo that with `git checkout project.godot`.

Windows and Linux export from the Windows machine. macOS exports from either, but do it on the Mac if you sign with an Apple account.

## A new version

Three places, by hand: `config/version` in **Project Settings** (it goes into testers' recording packages), and in the presets the Windows file and product version (four numbers, `0.2.0.0`) and the macOS short version and version (`0.2`).

## Linux

If the file does not start after unzipping: `chmod +x FullThrottleFlux.x86_64`.

## macOS

The app is signed without an Apple account ("ad hoc"), which is enough to run it on Apple silicon but not for Apple to trust it. A Mac that downloaded it blocks the first start. The player then opens **System Settings > Privacy & Security** and chooses **Open Anyway**.

With a paid Apple Developer account, on the Mac, in the macOS preset: set **Codesign** to *Xcode codesign* and enter the identity and team ID, then set **Notarization** to *Xcode notarytool*. Godot keeps passwords and keys in `.godot/export_credentials.cfg`, which git ignores.

Do not change the bundle identifier, `com.csmallfield.fullthrottleflux`, once a build is out.

The app asks for access to the Desktop when a player uses **Send race data**.

The app inside the zip is called `full_throttle_flux`, after the project name. Don't rename the project to change that: Godot names the folder with everyone's settings, records and laps after it.

## What is left out

`docs/`, the development parts of `tools/`, and `recordings_inbox/` and `recordings_library/` (testers' laps). The exclude filter lists them; it is the same in all three presets.

Some of `tools/` has to stay in: tracks and scripts use files from `art_pass`, `track_builder`, `track_surface`, `fork_lab` and `utopia`. If game code starts to use something from an excluded folder, it works in the editor and fails in the export, so test a build after such a change.

New ships, tracks and songs must be in their manifest (`ship_manifest.tres`, `track_manifest.tres`, the music manifest). Exported games can't search folders for them.

## Icon

The game still has Godot's default `icon.svg`. Replace it and all three exports use the new one.
