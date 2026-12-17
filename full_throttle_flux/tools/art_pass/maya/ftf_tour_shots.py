"""Art pass tutorial: the Maya pictures for docs/art-pass.

Builds Hairpin Alley with ftf_level_import, takes the pictures, then removes
what it built. Run in Maya's Script Editor (Python tab):

    import sys
    sys.path.append(r"D:/06_GitHub/Godot/full_throttle_flux/full_throttle_flux/tools/art_pass/maya")
    import ftf_tour_shots
    ftf_tour_shots.take(r"C:/some/folder")

Uses the first perspective model panel and the first Outliner; puts both back
as they were. The in-game and editor pictures come from art_pass_tour.gd and
art_pass_tour_editor.gd.
"""

import maya.cmds as cmds
from maya import OpenMayaUI as omui

import ftf_level_import as ftf

JSON = r"D:/03_projects/FTF_MPJ/data/level_assets/hairpin_alley/hairpin_alley_assets.json"
LEVEL = "hairpin_alley"
ROOT = "|FTF_hairpin_alley"


def _qt():
    try:
        import shiboken6 as shiboken
        from PySide6 import QtCore, QtWidgets
    except ImportError:
        import shiboken2 as shiboken
        from PySide2 import QtCore, QtWidgets
    return shiboken, QtCore, QtWidgets


def _grab(control, path):
    shiboken, QtCore, QtWidgets = _qt()
    ptr = omui.MQtUtil.findControl(control)
    if not ptr:
        return False
    QtWidgets.QApplication.processEvents()
    shiboken.wrapInstance(int(ptr), QtWidgets.QWidget).grab().save(path, "JPG", 90)
    return True


def take(out_dir, panel=None):
    panel = panel or next(p for p in cmds.getPanel(type="modelPanel")
                          if cmds.modelPanel(p, q=True, camera=True) == "persp")
    ftf.build(JSON)
    cam_prev = cmds.modelPanel(panel, q=True, camera=True)
    prev = dict(grid=cmds.modelEditor(panel, q=True, grid=True),
                da=cmds.modelEditor(panel, q=True, displayAppearance=True),
                hud=cmds.modelEditor(panel, q=True, hud=True))
    cam, shape = cmds.camera(name="ftf_doc_cam", farClipPlane=5e6, nearClipPlane=10, focalLength=30)
    cmds.modelPanel(panel, e=True, camera=cam)
    cmds.modelEditor(panel, e=True, grid=False, displayAppearance="smoothShaded", hud=False)
    done = []

    def look(eye, at):
        cmds.xform(cam, ws=True, t=eye)
        cmds.viewPlace(shape, eye=eye, lookAt=at)

    def blast(name):
        cmds.refresh(force=True)
        cmds.playblast(frame=cmds.currentTime(q=True), format="image", compression="jpg", quality=92,
                       completeFilename="%s/%s.jpg" % (out_dir, name), viewer=False,
                       showOrnaments=False, widthHeight=(1280, 720), percent=100, offScreen=True,
                       editorPanelName=panel, clearCache=True)
        done.append(name)

    try:
        # The whole level, from the same side as the Godot pictures.
        bb = cmds.exactWorldBoundingBox([ROOT + "|landmarks", ROOT + "|frontage", ROOT + "|tunnels"])
        c = [(bb[0] + bb[3]) / 2, 0.0, (bb[2] + bb[5]) / 2]
        reach = max(bb[3] - bb[0], bb[5] - bb[2])
        d = [-0.35, 0.75, 0.62]
        n = sum(x * x for x in d) ** 0.5
        cmds.select(clear=True)
        look([c[i] + d[i] / n * reach * 0.8 for i in range(3)], [c[0], -6000, c[2]])
        blast("maya_level")

        # select_near: everything within 300 m of lap distance 2,400.
        ftf.select_near(LEVEL, 2400, 300)
        sb = cmds.exactWorldBoundingBox(cmds.ls(sl=True))
        sc = [(sb[0] + sb[3]) / 2, (sb[1] + sb[4]) / 2, (sb[2] + sb[5]) / 2]
        sr = max(sb[3] - sb[0], sb[5] - sb[2])
        look([sc[0] - sr * 0.45, sc[1] + sr * 1.0, sc[2] + sr * 0.9], sc)
        blast("maya_select_near")

        # The Outliner, opened at the first landmark.
        ol = cmds.outlinerPanel(cmds.getPanel(type="outlinerPanel")[0], q=True, outlinerEditor=True)
        cmds.select(ROOT + "|landmarks|hp_landmarks_Pin00")
        cmds.outlinerEditor(ol, e=True, showSelected=True)
        if _grab(ol, "%s/maya_outliner.jpg" % out_dir):
            done.append("maya_outliner")
    finally:
        cmds.modelPanel(panel, e=True, camera=cam_prev)
        cmds.modelEditor(panel, e=True, grid=prev["grid"], displayAppearance=prev["da"], hud=prev["hud"])
        cmds.delete(cam)
        cmds.select(clear=True)
        ftf._cleanup(LEVEL)
    return done
