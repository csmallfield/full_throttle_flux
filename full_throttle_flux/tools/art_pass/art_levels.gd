extends RefCounted
class_name ArtLevels
## Per-level settings for the art pass tools (bake_assets.gd, export_level_assets.gd).
##
## A district's "group" rule says how its gray box nodes become assets:
##   "child"  -- every direct child of the district root is one asset
##   "prefix" -- the root holds side containers (Left / Right / Oversail);
##               inside each, nodes sharing a name stem are one asset
##               (B000, B000_Tower, B000_Ad -> B000; SkyBridgeTrim00 -> SkyBridge00)
## Under "child", "split" breaks named containers into one asset per child
## (see bake_assets.gd). "tiers" overrides the tier of single assets: "env" is
## for water, ground and cloud planes, which aren't modelled like buildings.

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
	"utopia": {
		"prefix": "ut",
		"dir": "res://scenes/tracks/utopia",
		"track": "res://scenes/tracks/test_circuit_3_live.tscn",
		"strip": ["UtopiaCity", "UtopiaLighting"],
		"district_scene": "res://scenes/tracks/utopia/districts/utopia_%s.tscn",
		"layout": "res://scenes/tracks/utopia/utopia_layout.tscn",
		"layout_root": "Utopia_Layout",
		# set pieces stay whole (tier hero); rows of buildings, towers and
		# pylons are split into one asset each (tier family)
		"districts": {
			"concourse": {"tier": "hero", "group": "child", "split": {"NorthFacades": {}}},
			"terraces": {"tier": "hero", "group": "child", "split": {"BayTowers": {}}},
			"skyway": {"tier": "hero", "group": "child", "rename": {"Cap": "Pylon"},
				"split": {"Pylons": {"by": "stem"}, "SkyArches": {}, "OuterNeedles": {}, "InnerQuay": {}}},
			"canyon": {"tier": "hero", "group": "child", "split": {"Walls": {}, "SkyBridges": {}}},
			"corner": {"tier": "hero", "group": "child", "split": {"Backdrop": {}}},
			"arcade": {"tier": "hero", "group": "child", "split": {"Flanks": {}}},
			"hairpin": {"tier": "hero", "group": "child"},
			"northloop": {"tier": "hero", "group": "child", "split": {"OuterTerraces": {"by": "stem"}}},
			"spirerun": {"tier": "hero", "group": "child", "split": {"Portals": {}, "Flanks": {}}},
			"viaduct": {"tier": "hero", "group": "child", "rename": {"Cap": "Pylon"},
				"split": {"Pylons": {"by": "stem"}, "Companions": {}}},
			"spiral": {"tier": "hero", "group": "child"},
			"eastsweep": {"tier": "hero", "group": "child", "split": {"SeaTowers": {}}},
			# the radial city: one asset per building (Fabric_T003) and per island
			"base": {"tier": "hero", "group": "child", "tiers": {"Water": "env"},
				"split": {"Fabric/*": {}, "FarSkyline": {}}},
			"mega": {"tier": "hero", "group": "child"},
		},
	},
	# track only so far: the gray box is being made in Maya against the
	# exported track, clearance envelope and distance markers. Asset scenes
	# go in scenes/tracks/the_drop/assets/<district>/<id>/ and are instanced
	# in the layout under one Node3D per district.
	"the_drop": {
		"prefix": "td",
		"dir": "res://scenes/tracks/the_drop",
		"track": "res://scenes/tracks/test_circuit_7_live.tscn",
		"strip": ["DropCity", "DropLighting"],
		"district_scene": "res://scenes/tracks/the_drop/districts/drop_%s.tscn",
		"layout": "res://scenes/tracks/the_drop/the_drop_layout.tscn",
		"layout_root": "TheDrop_Layout",
		"districts": {},
	},
	"swoopy": {
		"prefix": "sw",
		"dir": "res://scenes/tracks/swoopy",
		"track": "res://scenes/tracks/test_circuit_5_live.tscn",
		"strip": ["SwoopyCity", "SwoopyLighting"],
		"district_scene": "res://scenes/tracks/swoopy/districts/swoopy_%s.tscn",
		"layout": "res://scenes/tracks/swoopy/swoopy_layout.tscn",
		"layout_root": "Swoopy_Layout",
		# every district is one container of pieces: one asset per piece
		"districts": {
			"deck": {"tier": "family", "group": "child", "bare": true, "split": {"Girder": {}}},
			"piers": {"tier": "family", "group": "child", "bare": true, "split": {"Supports": {}}},
			"webs": {"tier": "family", "group": "child", "bare": true, "split": {"Links": {}}},
			"overhead": {"tier": "family", "group": "child", "bare": true, "split": {"Overhead": {}}},
			"platforms": {"tier": "family", "group": "child", "bare": true, "split": {"ServiceDecks": {}}},
			"needles": {"tier": "hero", "group": "child", "bare": true, "split_tier": "hero", "split": {"Needles": {}}},
			"spires": {"tier": "hero", "group": "child", "bare": true, "split_tier": "hero", "split": {"Megastructures": {}}},
			"clouds": {"tier": "env", "group": "child"},
			# the city below: 27 m lots, 54 x 27 bars and 54 x 54 blocks, by
			# height; city_a has the towers. Big chunks keep the draw calls down.
			"city": {"group": "prototypes", "scatter_name": "Blocks", "chunk_size": 2000.0,
				"tiers": {"Ground": "env", "River": "env"}, "classes": [
				{"name": "A_LotLow", "mat": "city_a", "long_max": 35.0, "h_max": 30.0},
				{"name": "A_LotMid", "mat": "city_a", "long_max": 35.0, "h_max": 60.0},
				{"name": "A_LotTall", "mat": "city_a", "long_max": 35.0, "h_max": 120.0},
				{"name": "A_LotTower", "mat": "city_a", "long_max": 35.0},
				{"name": "A_BarLow", "mat": "city_a", "short_max": 35.0, "h_max": 30.0},
				{"name": "A_BarMid", "mat": "city_a", "short_max": 35.0, "h_max": 60.0},
				{"name": "A_BarTall", "mat": "city_a", "short_max": 35.0},
				{"name": "A_BlockLow", "mat": "city_a", "h_max": 30.0},
				{"name": "A_BlockMid", "mat": "city_a"},
				{"name": "B_LotLow", "mat": "city_b", "long_max": 35.0, "h_max": 30.0},
				{"name": "B_LotMid", "mat": "city_b", "long_max": 35.0},
				{"name": "B_BarLow", "mat": "city_b", "short_max": 35.0, "h_max": 30.0},
				{"name": "B_BarMid", "mat": "city_b", "short_max": 35.0},
				{"name": "B_BlockLow", "mat": "city_b", "h_max": 30.0},
				{"name": "B_BlockMid", "mat": "city_b"},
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
