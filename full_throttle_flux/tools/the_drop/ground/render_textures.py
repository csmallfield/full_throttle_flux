"""Renders the ground's three materials with Substance and packs them for land/drop_ground.gdshader.

    python render_textures.py [snow] [rock] [ice]        (none named: all)

  snow  ftf_snow_windpack.py (beside this file)   ice  ftf_ice_shore.py (beside this file)
  rock  rock_cliff.sbsar of the SDB library (read only), with the settings below: dark, layered, no moss or lichen

The two graph scripts are copies: they are built in WORK (D:/04_projects/substance_experiments/<name>), where the .sbs and .sbsar
stay. Out, 2048 px, in scenes/tracks/the_drop/land/textures/:
  <id>_color.png   albedo (sRGB), height in the alpha
  <id>_data.png    normal x and y (OpenGL: x along +u, y along -v), roughness, ambient occlusion
Needs Substance Designer 11 (sbscooker, sbsrender), numpy and Pillow. Only when a material changes: the game reads the PNGs.
"""
import os
import shutil
import subprocess
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.normpath(os.path.join(HERE, "..", "..", "..", "scenes", "tracks", "the_drop", "land", "textures"))
WORK = "D:/04_projects/substance_experiments"
LIBRARY = "D:/04_projects/SDB/library"
BUILD = os.path.expanduser("~/.claude/skills/substance-graph-authoring/scripts/build.py")
RENDER = "C:/Program Files/Allegorithmic/Substance Designer/sbsrender.exe"
SIZE = 11

ROCK = {"structure": 2, "big_blocks": 0.45, "strata_angle": 0.015, "layering": 0.35, "fracture": 0.6, "cracks": 0.7, "ledges": 0.9,
        "chip_sharpness": 0.75, "columns": 0.0, "water_streaks": 0.25, "patina": 0.35, "ledge_debris": 0.1, "lichen": 0.0, "moss": 0.0,
        "stain": 0.12, "speckle": 0.05, "color_variation": 0.6, "wear": 0.3, "dirt": 0.2, "normal_intensity": 22,
        "rock_color": "0.235,0.235,0.245,1", "rock_color_2": "0.30,0.285,0.265,1", "stain_color": "0.34,0.25,0.18,1"}


def graph(name):
    """Builds a graph of ours and returns the folder with its maps."""
    work = os.path.join(WORK, name)
    os.makedirs(work, exist_ok=True)
    script = os.path.join(work, name + ".py")
    if os.path.abspath(script) != os.path.join(HERE, name + ".py"):
        shutil.copyfile(os.path.join(HERE, name + ".py"), script)
    subprocess.run([sys.executable, BUILD, script, "--size", str(SIZE)], check=True)
    return os.path.join(work, "renders")


def library(name, values):
    out = os.path.join(WORK, "ftf_ground_renders", name)
    os.makedirs(out, exist_ok=True)
    args = [RENDER, "render", "--engine", "d3d11pc", "--input", "%s/%s.sbsar" % (LIBRARY, name), "--output-path", out, "--output-format", "png",
            "--output-name", "{outputNodeName}", "--set-value", "$outputsize@%d,%d" % (SIZE, SIZE)]
    for key, value in values.items():
        args += ["--set-value", "%s@%s" % (key, value)]
    subprocess.run(args, check=True, stdout=subprocess.DEVNULL)
    return out


def read(folder, name):
    a = np.array(Image.open(os.path.join(folder, name + ".png"))).astype(np.float64)
    a /= 65535.0 if a.max() > 255 else 255.0
    return a


def pack(ident, folder, height_mid=None):
    color, height = read(folder, "basecolor")[..., :3], read(folder, "height")
    normal, rough, ao = read(folder, "normal"), read(folder, "roughness"), read(folder, "ambientocclusion")
    height, rough, ao = [a[..., 0] if a.ndim == 3 else a for a in (height, rough, ao)]
    low, high = np.percentile(height, [0.5, 99.5])
    height = np.clip((height - low) / (high - low), 0, 1)
    os.makedirs(OUT, exist_ok=True)

    def save(name, *planes):
        a = np.stack(planes, -1)
        Image.fromarray(np.round(np.clip(a, 0, 1) * 255).astype(np.uint8), "RGBA").save(os.path.join(OUT, "%s_%s.png" % (ident, name)), optimize=True)

    save("color", color[..., 0], color[..., 1], color[..., 2], height)
    save("data", normal[..., 0], 1.0 - normal[..., 1], rough, ao)
    lin = np.where(color <= 0.04045, color / 12.92, ((color + 0.055) / 1.055) ** 2.4)
    tilt = np.degrees(np.arccos(np.clip(normal[..., 2] * 2 - 1, -1, 1)))
    print("%s: albedo %s (linear mean), roughness %.2f, tilt %.0f degrees, height median %.2f" % (
        ident, np.round(lin.mean((0, 1)), 3), rough.mean(), tilt.mean(), np.median(height)))


if __name__ == "__main__":
    want = sys.argv[1:] or ["snow", "rock", "ice"]
    if "snow" in want:
        pack("snow", graph("ftf_snow_windpack"))
    if "ice" in want:
        pack("ice", graph("ftf_ice_shore"))
    if "rock" in want:
        pack("rock", library("rock_cliff", ROCK))
