extends "res://addons/worldbuilder/water/sea_tiles.gd"
## The world builder's wave tiles without its foam squares (see drop_sea_waves.gd): what's drawn doesn't depend on where the camera
## is or was, so nothing has to be caught up with after a jump, and nothing is drawn while the sea is out of sight.


## Only the first of the addon's three shaders. See prepare() there.
func prepare() -> bool:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return false
	var wide := PackedStringArray()
	for tile in SeaWaves.TILES:
		wide.append("%.1f" % tile.wide)
	var source := RDShaderSource.new()
	source.source_compute = TILES_GLSL.replace("@WIDE@", ", ".join(wide)).replace("@EACH@", str(SeaWaves.EACH))
	var made := _rd.shader_compile_spirv_from_source(source)
	if made.compile_error_compute != "":
		push_error("The sea's shader: " + made.compile_error_compute)
		return false
	_shaders.append(made)
	return true


func update(waves: SeaWaves, _eye := Vector2.ZERO) -> void:
	if _shaders.is_empty():
		return
	var values := PackedByteArray()
	if _seen != waves.changed:
		_seen = waves.changed
		values = waves.for_tiles().to_byte_array()
	RenderingServer.call_on_render_thread(_draw_waves.bind(values, SeaWaves.part_at(waves.clock)))
	if not ready and _made:
		ready = true
		for k in 3:
			_textures()[k].texture_rd_rid = _pictures[k]


func give(to: ShaderMaterial) -> void:
	to.set_shader_parameter(&"sea_move_tex", moved)
	to.set_shader_parameter(&"sea_slope_tex", slopes)
	to.set_shader_parameter(&"sea_pull_tex", pulled)


func _textures() -> Array[Texture2DArrayRD]:
	return [moved, slopes, pulled]


# On the render thread. The first part of the addon's _set_up.
func _draw_waves(values: PackedByteArray, part: float) -> void:
	if not _made:
		if values.is_empty():
			return
		var shader := _keep(_rd.shader_create_from_spirv(_shaders[0]))
		_pipes.append(_keep(_rd.compute_pipeline_create(shader)))
		_waves = _keep(_rd.storage_buffer_create(values.size(), values))
		for k in 3:
			var format := RDTextureFormat.new()
			format.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
			format.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
			format.width = SIDE
			format.height = SIDE
			format.array_layers = 4
			format.mipmaps = LEVELS
			format.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
			_pictures.append(_keep(_rd.texture_create(format, RDTextureView.new())))
		for level in LEVELS:
			var uniforms: Array[RDUniform] = [_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 3, [_waves])]
			for k in 3:
				var copy := _keep(_rd.texture_create_shared_from_slice(RDTextureView.new(), _pictures[k], 0, level, 1, ALL_LAYERS))
				uniforms.append(_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, k, [copy]))
			_sets.append(_keep(_rd.uniform_set_create(uniforms, shader, 0)))
		_made = true
	elif not values.is_empty():
		_rd.buffer_update(_waves, 0, values.size(), values)
	var list := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(list, _pipes[0])
	for level in LEVELS:
		var side := SIDE >> level
		_rd.compute_list_bind_uniform_set(list, _sets[level], 0)
		_rd.compute_list_set_push_constant(list, PackedFloat32Array([side, part, 0.0 if level == 0 else 1.0, 0.0]).to_byte_array(), 16)
		@warning_ignore("integer_division")
		var groups := maxi(side / 8, 1)
		_rd.compute_list_dispatch(list, groups, groups, 4)
	_rd.compute_list_end()
