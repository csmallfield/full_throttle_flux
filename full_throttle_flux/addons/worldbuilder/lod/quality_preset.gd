class_name QualityPreset
extends Resource
## (G13) How much distance work to do, so the machine decides, not the code (TDD 14 "Quality
## presets"). Three built in (`named`: low, medium, high), or any saved .tres of this class. `apply`
## hands it to what the addon owns: the map's scatter ranges (and the streamer's loaded pieces), the
## detail ring and the far-ground textures, the sun's shadow distances when given one, and the
## anti-aliasing and shadow filtering of a viewport when given one. The environment (haze, sky) stays
## the host's business; `sky_quality` is there for a host's WorldSky to read. Not baked: nothing here
## remakes the map.


## (clean foliage 5) loaded when applied, not preloaded: a preload here made a load cycle (static variables left empty)
const LEAF_EDGES := "res://addons/worldbuilder/lod/leaf_edges.gd"
const NAMES: Array[String] = ["low", "medium", "high"]

@export var id: String = "high"
@export var detail_radius_m: float = 128.0     ## DetailRing.radius_m (its falloff shrinks with it)
@export var detail_density: float = 1.0        ## DetailRing.density_scale, 0..1
@export var detail_threads: int = 3            ## (G17) DetailRing.build_threads, 1..4
@export var range_scale: float = 1.0           ## every scatter kind's visible_m × this
@export var shadow_scale: float = 1.0          ## every scatter kind's shadow_m × this
@export var shadow_distance_m: float = 320.0   ## the sun's directional_shadow_max_distance
@export var shadow_splits := Vector3(0.06, 0.18, 0.45)   ## the sun's split 1..3, shares of that
@export var shadow_blend_splits: bool = false   ## reads shadows twice near every split: 1.0-1.3 ms in a forest, no visible difference
@export_range(0.0, 1.0) var shadow_fade_start: float = 0.8   ## (clean foliage 3) sun shadows fade out from this share of their distance
@export var far_textures: bool = true          ## far-ground colour and normal textures (FarTextures)
@export var second_scale: bool = true          ## the terrain's larger second albedo scale at range
@export var hex_tiling: bool = true            ## (G14) hex tiling on layers that ask for it (else macro)
@export_enum("off", "low", "medium", "high") var water_reflections: int = 3   ## WaterLook.REFLECTIONS: how well water mirrors the land
@export var water_light: bool = true           ## the moving net of light on shallow beds
@export var water_spray_m: float = 120.0       ## spray at falls is drawn up to here; 0: none
@export_enum("off:0", "2x:2", "4x:4", "8x:8") var msaa: int = 4   ## the viewport's 3D MSAA (alpha-cut leaves use it for alpha to coverage: LeafEdges)
@export_enum("off", "fxaa", "smaa") var post_aa: String = "smaa"   ## the viewport's screen-space AA after MSAA, for shader aliasing
@export_range(0, 5) var soft_shadows: int = 3  ## directional soft-shadow filter: 0 hard ... 5 ultra (RenderingServer)
@export var shadow_atlas_px: int = 8192        ## the directional shadow atlas (all 4 splits share it)
@export_enum("low", "medium", "high", "ultra") var sky_quality: String = "high"   ## for WorldSky.cloud_quality


## One of NAMES; null for anything else.
static func named(preset: String) -> QualityPreset:
	var q := QualityPreset.new()
	q.id = preset
	match preset:
		"low":
			q.detail_radius_m = 54.0
			q.detail_density = 0.5
			q.detail_threads = 1
			q.range_scale = 0.6
			q.shadow_scale = 0.5
			q.shadow_distance_m = 120.0
			q.shadow_splits = Vector3(0.1, 0.3, 0.6)
			q.far_textures = false
			q.second_scale = false
			q.hex_tiling = false
			q.water_reflections = 1
			q.water_light = false
			q.water_spray_m = 40.0
			q.msaa = 0
			q.post_aa = "fxaa"
			q.soft_shadows = 1
			q.shadow_atlas_px = 2048
			q.sky_quality = "low"
		"medium":
			q.detail_radius_m = 85.0
			q.detail_density = 0.75
			q.detail_threads = 2
			q.range_scale = 0.8
			q.shadow_scale = 0.75
			q.shadow_distance_m = 200.0
			q.shadow_splits = Vector3(0.08, 0.22, 0.5)
			q.water_reflections = 2
			q.water_spray_m = 80.0
			q.msaa = 2
			q.post_aa = "smaa"
			q.soft_shadows = 2
			q.shadow_atlas_px = 4096
			q.sky_quality = "medium"
		"high":
			pass
		_:
			return null
	return q


## (Clean foliage 5) Whether alpha-cut foliage gets a sharpened edge for alpha to coverage (only MSAA has the samples
## for it), or a plain cut.
func leaf_edges_sharpened() -> bool:
	return msaa > 0


## Every problem, as "key: what"; empty when it's fine.
func problems() -> PackedStringArray:
	var out := PackedStringArray()
	if detail_radius_m < 0.0 or detail_radius_m > DetailChecks.MAX_REACH_M:
		out.append("detail_radius_m: 0..%.0f (the ring's cells are 16 m; 0 turns it off)" % DetailChecks.MAX_REACH_M)
	if detail_threads < 1 or detail_threads > 4:
		out.append("detail_threads: 1..4")
	if detail_density < 0.0 or detail_density > 1.0:
		out.append("detail_density: 0..1")
	if range_scale < 0.25 or range_scale > 4.0:
		out.append("range_scale: 0.25..4")
	if shadow_scale < 0.0 or shadow_scale > 4.0:
		out.append("shadow_scale: 0..4")
	if shadow_distance_m < 20.0 or shadow_distance_m > 2000.0:
		out.append("shadow_distance_m: 20..2000")
	if not (shadow_splits.x > 0.0 and shadow_splits.x < shadow_splits.y and shadow_splits.y < shadow_splits.z
			and shadow_splits.z < 1.0):
		out.append("shadow_splits: rising shares between 0 and 1")
	if water_reflections < 0 or water_reflections > 3:
		out.append("water_reflections: 0..3")
	if water_spray_m < 0.0 or water_spray_m > 1000.0:
		out.append("water_spray_m: 0..1000")
	if not msaa in [0, 2, 4, 8]:
		out.append("msaa: 0, 2, 4 or 8")
	if not post_aa in ["off", "fxaa", "smaa"]:
		out.append("post_aa: off, fxaa or smaa")
	if soft_shadows < 0 or soft_shadows > 5:
		out.append("soft_shadows: 0..5")
	if not shadow_atlas_px in [1024, 2048, 4096, 8192, 16384]:
		out.append("shadow_atlas_px: a power of two, 1024..16384")
	if not sky_quality in ["low", "medium", "high", "ultra"]:
		out.append("sky_quality: low, medium, high or ultra")
	return out


## Hands the preset to whatever is given (any may be null). Main thread; a one-off, not a streaming
## step (WorldStreamer.apply_ranges walks the loaded pieces once).
func apply(map: StreamedMap, streamer: WorldStreamer = null, ring: DetailRing = null, sun: DirectionalLight3D = null,
		viewport: Viewport = null) -> void:
	assert(problems().is_empty(), "QualityPreset %s: %s" % [id, ", ".join(problems())])
	if map:
		map.range_scale = range_scale
		map.shadow_scale = shadow_scale
		map.use_far_textures(far_textures)
		if map.water_look():
			map.water_look().use(self)
		for material in [map.ground_material, map.far_material]:
			if material is ShaderMaterial:
				(material as ShaderMaterial).set_shader_parameter(&"second_scale_on", second_scale)
				(material as ShaderMaterial).set_shader_parameter(&"hex_on", hex_tiling)
	if streamer:
		streamer.apply_ranges()
		if streamer.water:
			streamer.water.spray_m = water_spray_m
	if ring:
		ring.radius_m = detail_radius_m
		ring.enabled = detail_radius_m > 0.0 and ring.enabled
		ring.density_scale = detail_density
		ring.build_threads = detail_threads
	if sun:
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
		sun.directional_shadow_max_distance = shadow_distance_m
		sun.directional_shadow_split_1 = shadow_splits.x
		sun.directional_shadow_split_2 = shadow_splits.y
		sun.directional_shadow_split_3 = shadow_splits.z
		sun.directional_shadow_blend_splits = shadow_blend_splits
		sun.directional_shadow_fade_start = shadow_fade_start
	if viewport:
		viewport.msaa_3d = {0: Viewport.MSAA_DISABLED, 2: Viewport.MSAA_2X, 4: Viewport.MSAA_4X, 8: Viewport.MSAA_8X}[msaa]
		viewport.screen_space_aa = {"off": Viewport.SCREEN_SPACE_AA_DISABLED, "fxaa": Viewport.SCREEN_SPACE_AA_FXAA,
			"smaa": Viewport.SCREEN_SPACE_AA_SMAA}[post_aa]
		RenderingServer.directional_soft_shadow_filter_set_quality(soft_shadows as RenderingServer.ShadowQuality)
		RenderingServer.directional_shadow_atlas_set_size(shadow_atlas_px, true)
	if map:   # (clean foliage 5) leaf, plant card and impostor edges: alpha to coverage with MSAA, a plain cut without
		load(LEAF_EDGES).apply(map, leaf_edges_sharpened(), ring)
