class_name LayerTextures
extends RefCounted
## A recipe's packed ground layer textures (G9, TDD 9 "Getting them into the game"), as
## tools/layers/pack_layers.gd committed them under recipes/<name>/layers/:
##   albedo_height.res    Texture2DArray: RGB albedo (sRGB), A height (every layer normalised alike)
##   normal_rough_ao.res  Texture2DArray: R/G normal x/y (+y along +v), B roughness, A AO
##   macro.res            optional ImageTexture of layers.json's macro field (one channel)
##   packed.json          the slots (layers.json order of the layers with a "texture"), average colours
## `open` returns null when the recipe has no packed set (or nothing in it matches layers.json); the
## terrain then draws G8's flat colours. A textured layer packed.json doesn't know (not packed yet)
## is drawn in its flat colour and named in `problems`. Plain data, loaded from files; no import step.

const FOLDER := "layers"
const PACKED := "packed.json"
const MACRO := "macro.res"

var albedo: Texture2DArray
var material: Texture2DArray
var macro: Texture2D            ## null when the recipe has no macro or it isn't packed
var size_px: int = 0
## Per splat layer (layers.json order): the array slot, or -1 for a layer drawn in its flat colour.
var slots := PackedInt32Array()
## Per splat layer: the packed average colour (sRGB), or the flat colour where there is none.
var averages := PackedColorArray()
var problems := PackedStringArray()


## The packed set of `recipe` (its folder's layers/, or (G18) its `packed_from` recipe's), or null
## when there is none.
static func open(recipe: GroundRecipe) -> LayerTextures:
	if recipe.folder == "":
		return null
	var folder := recipe.folder.path_join(FOLDER)
	if recipe.layer_packed_from != "":
		folder = recipe.folder.trim_suffix("/").get_base_dir().path_join(recipe.layer_packed_from).path_join(FOLDER)
	var packed_path := folder.path_join(PACKED)
	if not FileAccess.file_exists(packed_path):
		return null
	var packed: Variant = JSON.parse_string(FileAccess.get_file_as_string(packed_path))
	if not packed is Dictionary or not packed.get("layers") is Array:
		push_warning("%s: not a packed layer set; drawing flat colours" % packed_path)
		return null
	var t := LayerTextures.new()
	var by_id := {}
	for entry: Variant in packed.layers:
		if entry is Dictionary and entry.has("id") and entry.has("slot"):
			by_id[entry.id] = entry
	var any := false
	for layer: Dictionary in recipe.layers:
		var c: Array = layer.color
		var entry: Variant = by_id.get(layer.id) if layer.has("texture") else null
		if entry == null:
			if layer.has("texture"):
				t.problems.append("layer %s has a texture block but isn't packed (run tools/layers)" % layer.id)
			t.slots.append(-1)
			t.averages.append(Color(c[0], c[1], c[2]))
			continue
		any = true
		t.slots.append(int(entry.slot))
		var a: Array = entry.get("average_color", c)
		t.averages.append(Color(a[0], a[1], a[2]))
	if not any:
		return null
	t.albedo = load(folder.path_join(str(packed.get("albedo_height", "albedo_height.res")))) as Texture2DArray
	t.material = load(folder.path_join(str(packed.get("normal_rough_ao", "normal_rough_ao.res")))) as Texture2DArray
	if t.albedo == null or t.material == null:
		push_warning("%s: the packed arrays are missing; drawing flat colours" % folder)
		return null
	t.size_px = t.albedo.get_width()
	if not recipe.layer_macro.is_empty() and ResourceLoader.exists(folder.path_join(MACRO)):
		t.macro = load(folder.path_join(MACRO)) as Texture2D
	return t


## The far ground's colour per splat layer: an explicit far_color, else the packed average (when
## `textures` has the layer), else the flat colour.
static func far_colors(recipe: GroundRecipe, textures: LayerTextures) -> PackedColorArray:
	var out := PackedColorArray()
	for k in recipe.layers.size():
		var layer: Dictionary = recipe.layers[k]
		var c: Array = layer.get("far_color", layer.color)
		if not layer.has("far_color") and textures != null and textures.slots[k] >= 0:
			out.append(textures.averages[k])
		else:
			out.append(Color(c[0], c[1], c[2]))
	return out
