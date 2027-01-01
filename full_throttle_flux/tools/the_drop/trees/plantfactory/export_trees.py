# The Drop's conifers out of Plant Factory: each as a plain FBX (+ Maps/) and one path-traced picture of the original.
# Run with run_pf.ps1. Environment: PF_OUT (folder, large: keep it out of the project), PF_ONLY (comma list of names).
# Writes <OUT>/<name>/plant.fbx, <OUT>/<name>/vue.png, <OUT>/<name>/stats.json and <OUT>/log.txt.
import os, json, time, shutil, traceback
OUT = os.environ["PF_OUT"]
CAT = r"D:\05_eon\catalog\Coniferous"
OPTIONS = r"D:\05_eon\exports\godot_trial\tools\export_options_full.txt"   # every option's name, to put them all back to factory
# name -> (catalog file, preset, seed)
TREES = {
    "engelmann": ("Picea engelmannii LD", "Forest 1 mat 100", 3),
    "norway": ("Picea abies LD", "Forest 1 mat 100", 2),
    "black": ("Picea mariana LD", "Boreal mat 100", 1),
    "arctic": ("Picea mariana LD", "Arctic mat 75", 1),
    "young": ("Picea engelmannii LD", "Standard mat 25", 1),
    "lodgepole": ("Pinus contorta var latifolia forest LD", "Branchy 1 mat 100", 1),
    "lodgepole_b": ("Pinus contorta var latifolia forest LD", "Rocket mat 100", 1),
}
ONLY = [n for n in os.environ.get("PF_ONLY", "").split(",") if n]
os.makedirs(OUT, exist_ok=True)
LOG = open(os.path.join(OUT, "log.txt"), "a", encoding="utf8"); T0 = time.time()
def log(*a): LOG.write("[%6.1fs] " % (time.time() - T0) + " ".join(str(x) for x in a) + "\n"); LOG.flush()
def G(n): return globals()[n]
NAMES = [l.split(" (")[0].strip() for l in open(OPTIONS) if l.startswith("   ")]
first = True
try:
    G("EnableMessageBoxes")(False)
    for name, (tpf, preset, seed) in TREES.items():
        if ONLY and name not in ONLY:
            continue
        try:
            G("LoadPlant")(os.path.join(CAT, tpf + ".tpf"), 1); G("WaitForGeometry")()
            presets = [G("GetPresetName")(i).strip() for i in range(G("GetPresetNumber")())]
            G("ApplyPreset")(presets.index(preset)); G("GeneralParameterSetSeed")(seed); G("UpdateVariation")(); G("WaitForGeometry")()
            folder = os.path.join(OUT, name); os.makedirs(folder, exist_ok=True)
            stats = {"plant": tpf, "preset": preset, "seed": seed, "polys": G("GetNumberOfPolygons")(), "leaves": G("GetLeafNumber")(), "height": round(G("GetPlantHeight")(), 3)}
            json.dump(stats, open(os.path.join(folder, "stats.json"), "w"), indent=1)
            for n in NAMES:
                try: G("ResetExportOption")(n)
                except Exception: pass
            if first:   # options set by a script apply one export late
                G("ExportAsMesh")(os.path.join(OUT, "_warmup", "x.fbx"))
                shutil.rmtree(os.path.join(OUT, "_warmup"), ignore_errors=True)
                first = False
            G("ExportAsMesh")(os.path.join(folder, "plant.fbx"))
            log("exported", name, json.dumps(stats), os.path.getsize(os.path.join(folder, "plant.fbx")))
            G("RenderToFile")(os.path.join(folder, "vue.png"), "VUE", 700, 1100)
            log("rendered", name)
        except Exception:
            log("FAILED", name, traceback.format_exc())
except Exception:
    log("FATAL", traceback.format_exc())
finally:
    log("done"); LOG.close()
    try: G("Exit")(False, 0)
    except Exception: pass
