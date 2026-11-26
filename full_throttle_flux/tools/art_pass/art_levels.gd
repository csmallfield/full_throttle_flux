extends RefCounted
class_name ArtLevels
## Per-level settings for the art pass tools (bake_assets.gd, export_level_assets.gd).
##
## A district's "group" rule says how its gray box nodes become assets:
##   "child"  -- every direct child of the district root is one asset
##   "prefix" -- the root holds side containers (Left / Right / Oversail);
##               inside each, nodes sharing a name stem are one asset
##               (B000, B000_Tower, B000_Ad -> B000; SkyBridgeTrim00 -> SkyBridge00)

const DEFAULT_OUT := "D:/03_projects/FTF_MPJ/data/level_assets"

const LEVELS := {
	"hairpin_alley": {
		"prefix": "hp",
		"dir": "res://scenes/tracks/hairpin_alley",
		"track": "res://scenes/tracks/test_circuit_6_live.tscn",
		"strip": ["HairpinCity", "HairpinLighting"],
		"district_scene": "res://scenes/tracks/hairpin_alley/districts/hairpin_%s.tscn",
		"layout": "res://scenes/tracks/hairpin_alley/hairpin_layout.tscn",
		"layout_root": "Hairpin_Layout",
		"districts": {
			"landmarks": {"tier": "hero", "group": "child"},
			"frontage": {"tier": "family", "group": "prefix"},
			# one scene per tunnel: bore, ribs, neon, portals, the megablock it cuts through
			"tunnels": {"tier": "hero", "group": "child"},
			# one scene per corner: billboard + approach gantry
			"signs": {"tier": "family", "group": "child"},
			"ground": {"tier": "family", "group": "prefix", "side": false,
				"rename": {"Cap": "Pylon"}, "hero": ["Street"]},
			"lights": {"group": "lights",
				"attach": {
					"TunnelLights": {"to": "tunnels", "by": "prefix"},  # GateTunnel_03 -> GateTunnel
					"SignSpill": {"to": "signs", "by": "nearest"},      # nearest corner billboard
				},
				"shared": {"DeckLights": "DeckLight"}},
			# background city: first matching class wins (long side and height in metres)
			"infill": {"group": "prototypes", "scatter_name": "BackgroundCity", "classes": [
				{"name": "CoreLow", "mat": "night_windows", "long_max": 95.0, "h_max": 32.0},
				{"name": "CoreMid", "mat": "night_windows", "long_max": 95.0, "h_max": 50.0},
				{"name": "CoreHigh", "mat": "night_windows", "long_max": 95.0},
				{"name": "SkylineLow", "mat": "night_windows", "h_max": 32.0},
				{"name": "SkylineMid", "mat": "night_windows", "h_max": 50.0},
				{"name": "SkylineHigh", "mat": "night_windows"},
				{"name": "TowerShort", "mat": "night_windows_tower", "h_max": 70.0},
				{"name": "TowerTall", "mat": "night_windows_tower"},
			]},
		},
	},
}

static func get_level(level: String) -> Dictionary:
	if not LEVELS.has(level):
		push_error("unknown level '%s' (known: %s)" % [level, ", ".join(LEVELS.keys())])
		return {}
	return LEVELS[level]

## Loads the race track with the city and lighting removed, adds it to the
## tree (the spline helper needs it there) and returns it.
static func load_track(tree: SceneTree, cfg: Dictionary) -> Node3D:
	var track: Node3D = load(cfg.track).instantiate()
	for n in cfg.strip:
		if track.has_node(n):
			track.get_node(n).free()
	tree.root.add_child(track)
	return track

## Track distance and lateral offset of a world position (lat + = right of travel).
static func track_coords(kit: UtopiaKit, p: Vector3) -> Vector2:
	var off := kit.helper.world_to_spline_offset(kit.road_xf.affine_inverse() * p)
	var d := off * kit.length
	var lat := (p - kit.center(d)).dot(kit.right_flat(d))
	return Vector2(d, lat)

static func ensure_dir(res_or_abs: String) -> void:
	var p := res_or_abs
	if p.begins_with("res://"):
		p = ProjectSettings.globalize_path(p)
	DirAccess.make_dir_recursive_absolute(p)
