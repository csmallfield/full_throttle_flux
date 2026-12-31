class_name Wind
extends RefCounted
## Wind for a map's scatter kinds (wind.gdshaderinc). The motion runs in the vertex shaders on the
## shaders' own clock; this only hands them the weather. Call `apply` once a map's kinds are built
## (after ImpostorBaker.bake, so impostors are included) and again whenever the wind changes; it costs
## a few uniform writes per kind, nothing per tree.
##
## A kind takes part when a material on its mesh has a `wind_strength` uniform (its shader includes
## wind.gdshaderinc). Its impostor then gets the same direction, strength and trunk settings, so the
## quad leans like the mesh's trunk; kinds without wind keep still impostors. Given the map's detail ring,
## its kinds (grass, small plants) and the terrain's gust shade under them take the same weather.

## The uniforms copied from a kind's mesh material to its impostor, so both sway alike.
const SHARED := [&"wind_height", &"wind_trunk", &"wind_speed", &"wind_gustiness", &"wind_gust_size_m",
		&"wind_gust_speed_mps"]


## direction: where the wind blows to, on the ground (x, z), any length. strength: 0 calm, 1 a strong
## breeze, 2 a gale, 3 a storm (as high as the sea goes). detail: the map's DetailRing, if any. Returns how many scatter
## kinds have wind.
static func apply(map: StreamedMap, direction: Vector2, strength: float, detail: DetailRing = null) -> int:
	var dir := direction.normalized() if direction.length() > 1e-6 else Vector2(1, 0)
	if detail:
		detail.wind_direction = dir
		detail.wind_strength = strength
	if map.water_look():
		map.water_look().set_wind(dir, strength)
	var kinds := 0
	for about: Scatter in map.scatters:
		if about.mesh == null:
			continue
		var source: ShaderMaterial = null
		for i in about.mesh.get_surface_count():
			var m := about.mesh.surface_get_material(i)
			if has_wind(m):
				source = m as ShaderMaterial
				(m as ShaderMaterial).set_shader_parameter(&"wind_direction", dir)
				(m as ShaderMaterial).set_shader_parameter(&"wind_strength", strength)
		for shadow: Mesh in [about.shadow_mesh] + about.shadow_levels if about.shadow_mesh else []:   # (clean foliage 3) and its levels
			for i in shadow.get_surface_count():
				var m := shadow.surface_get_material(i) as ShaderMaterial
				if has_wind(m):
					m.set_shader_parameter(&"wind_direction", dir)
					m.set_shader_parameter(&"wind_strength", strength)
		if source == null:
			continue
		kinds += 1
		var imp := about.impostor_material as ShaderMaterial
		if imp and has_wind(imp):
			imp.set_shader_parameter(&"wind_direction", dir)
			imp.set_shader_parameter(&"wind_strength", strength)
			for k in SHARED:
				var v: Variant = source.get_shader_parameter(k)
				if v != null:
					imp.set_shader_parameter(k, v)
	return kinds


## Whether a material's shader includes wind.gdshaderinc.
static func has_wind(material: Material) -> bool:
	if not material is ShaderMaterial or (material as ShaderMaterial).shader == null:
		return false
	for u in (material as ShaderMaterial).shader.get_shader_uniform_list():
		if u.name == "wind_strength":
			return true
	return false
