#!/bin/bash
# Rebuilds the summit tower's package for The Drop from its film model. About 20 minutes; only when patch_model.py or the source changes.
#
#   bash tools/the_drop/tower/build_tower.sh <empty work folder outside the project>
#
# Source (read only, kept out of git): asset_experiments/building_03 in this repo's folder. Steps come from the building-assets skill's template.
# Needs Blender 5.0, Python with numpy, scipy and Pillow, and the skill (SKILL=... if it isn't in ~/.claude/skills).
# Afterwards: godot --headless --path . --import, then look at it. If footprint.png changed, rebuild the land and the forest too.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; GAME="$(cd "$HERE/../../.." && pwd)"; SRC="$GAME/../asset_experiments/building_03"
T="${SKILL:-$HOME/.claude/skills/building-assets}/template"; W="$1"
[ -n "$W" ] && [ -d "$SRC" ] && [ -d "$T" ] || { sed -n 2,10p "$0"; exit 1; }
mkdir -p "$W/game" "$W/work" "$W/review"
cp "$SRC"/*.py "$W/"; cp -r "$SRC/ref" "$W/"
cp "$T"/{bld,build,connect,connect_dump,touch,clash}.py "$T/run.sh" "$W/"
cp "$T"/game/*.py "$T"/game/*.sh "$W/game/"; cp -r "$T/game/godot_test" "$W/game/"
python "$HERE/patch_model.py" "$W"
cd "$W"
bash run.sh build; ls ./*.blend > /dev/null        # stops here if the build failed
bash run.sh connect .05 0 30 solid          # floating parts and braces through openings
python "$HERE/footprint.py" "$W/work/pieces.npz"
cd game && bash build_game.sh 1 2 3 4 5 6 kept
A="$GAME/scenes/tracks/the_drop/assets/summit/td_summit_Tower"
cp export/summit_tower/summit_tower.glb "$A/"                 # the materials, the scene and the import settings in the project stay
cp export/summit_tower/textures/*.png "$A/textures/"
python "$HERE/lighten.py"                                      # as light as a race needs it
echo "installed in $A"
