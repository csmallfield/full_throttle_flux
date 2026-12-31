# Plant Factory's own pictures of library plants, to choose from before anything is exported.
# Run with run_pf.ps1. Environment: PF_OUT (folder), PF_LIST (json file: [[name, catalog file, preset, seed], ...]),
# PF_MODE "LRT" (viewport, seconds) or "VUE" (path-traced, half a minute). Writes <OUT>/<name>.png and render_log.txt.
import os, json, time, traceback
OUT = os.environ["PF_OUT"]; LIST = json.load(open(os.environ["PF_LIST"])); MODE = os.environ.get("PF_MODE", "LRT")
W, H = [int(x) for x in os.environ.get("PF_SIZE", "700x1000").split("x")]
CAT = r"D:\05_eon\catalog\Coniferous"
os.makedirs(OUT, exist_ok=True)
LOG = open(os.path.join(OUT, "render_log.txt"), "w", encoding="utf8"); T0 = time.time()
def log(*a): LOG.write("[%6.1fs] " % (time.time() - T0) + " ".join(str(x) for x in a) + "\n"); LOG.flush()
def G(n): return globals()[n]
last = None
try:
    G("EnableMessageBoxes")(False)
    for name, tpf, preset, seed in LIST:
        try:
            if tpf != last:
                G("LoadPlant")(os.path.join(CAT, tpf + ".tpf"), 1); G("WaitForGeometry")(); last = tpf
                presets = [G("GetPresetName")(i).strip() for i in range(G("GetPresetNumber")())]
            G("ApplyPreset")(presets.index(preset)); G("GeneralParameterSetSeed")(seed); G("UpdateVariation")(); G("WaitForGeometry")()
            G("RenderToFile")(os.path.join(OUT, name + ".png"), MODE, W, H)
            log(name, "|", tpf, "|", preset, "| seed", seed, "| polys", G("GetNumberOfPolygons")(), "h %.2f" % G("GetPlantHeight")())
        except Exception: log("FAILED", name, traceback.format_exc())
except Exception: log("FATAL", traceback.format_exc())
finally:
    log("done"); LOG.close()
    try: G("Exit")(False, 0)
    except Exception: pass
