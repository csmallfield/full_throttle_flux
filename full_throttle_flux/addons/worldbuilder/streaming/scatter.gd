# Copied from godot-ai-playground @ 12c8411 (streaming/scatter.gd); owned by this repo now.
class_name Scatter
extends Resource
## One kind of thing that a StreamedMap has hundreds of, such as a rock. Where they are is in the map's `scattered`.
## Made from a recipe's asset file by AssetBuilder (G3).

@export var name: String
@export var id: String                ## The asset's ID (its file name in the recipe's assets/).
@export var mesh: Mesh
@export var shape: Shape3D            ## Shared by all of them, and scaled. Null when it doesn't block walking.
@export var shape_at: Vector3         ## Its middle, for a scale of 1.
@export var far_color: Color          ## Of the stand-ins you see from far away.
@export var blocks_walking: bool = true   ## False: no collision, not in navigation, no far stand-in.
@export var footprint: float = 0.0    ## Radius in metres at a scale of 1, kept clear of roads, levels and footprints.
## Above 0: a long thing lying along its own z axis, this far each way from its middle (metres at scale
## 1; the asset's `lies_m`). Its footprint is then a capsule (`footprint` round that line), and
## StreamedMap.placed tilts each one to rest on the ground under its two ends.
@export var lies_m: float = 0.0
@export var tags: PackedStringArray
## (G5) A promoted kind can change in play (be taken, broken): its records are in the map's
## `promoted` lists, not `scattered`, and each becomes a node through WorldHost.make_promoted.
@export var promoted: bool = false
@export var thing: String             ## The promoted kind's scene (the asset's `thing`).
## (G13) Where its look ends, in metres from the camera to (a chunk of) the piece's instances, with a
## dithered fade (StreamedMap._looks). 0: no end, shown as long as its piece is loaded (kinds that get
## a far stand-in, so the far ground takes over exactly when the piece unloads). From the asset's
## `visible_m`, else AssetBuilder's default by size.
@export var visible_m: float = 0.0
## (G13) Shadows: cast within this many metres (a shadow-only copy of the look, ending here); 0: never
## casts; below 0: casts wherever it's seen. From the asset's `shadow_m`, else a default by size.
@export var shadow_m: float = -1.0
## A simpler mesh that casts the shadows in place of the look and its impostor (the asset's
## `shadow_mesh`). Null: the look casts its own.
@export var shadow_mesh: Mesh
## (G14) The asset's impostor kind ("none", "card", "octahedral") and where its mesh hands over to it
## (metres, before range_scale). The impostor itself is made at play time (ImpostorBaker), so these
## two run-time fields stay null in headless tests and until it's made: then the mesh shows as before.
@export var impostor: String = "none"
@export var impostor_m: float = 0.0
@export var far_impostor: bool = false   ## Its impostor also stands on the far ground (StreamedMap.far_impostors).
var impostor_material: Material
var impostor_mesh: Mesh
## (Clean foliage 2) True when every surface of the mesh includes lod/handover.gdshaderinc (ImpostorBaker sets it with the
## impostor): then each tree hands over by its own distance (StreamedMap.set_ranges); otherwise the chunks fade as before.
var impostor_hands_over: bool = false
## (Clean foliage 3) Run time, from shadow_mesh (ShadowLevels.prepare): one mesh for each of its levels of detail, finest
## first, where each begins (metres, before StreamedMap's scales), and whether they're separate triangles (thin out one
## by one). Empty: the shadow mesh is drawn whole, with Godot's own levels, as before.
var shadow_levels: Array[Mesh] = []
var shadow_level_m: PackedFloat32Array
var shadow_soup: bool = false
## (Clean foliage 3) Run time (ShadowLevels.prepare): true when its plants stop casting one by one, in their shaders
## (StreamedMap.set_cast), not a chunk at a time.
var cast_fades: bool = false
