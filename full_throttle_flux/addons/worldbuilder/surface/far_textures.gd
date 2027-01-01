class_name FarTextures
extends RefCounted
## (G13) The far ground's textures, made at bake from the 2 m data (TDD 14 "Terrain"), one texel per
## height sample, for the whole map (texel i, j is sample i, j: world corner + (i, j) × cell):
##
##   far_albedo  RGBA8, sRGB: the splat × each layer's far colour (the colours the far material
##               already uses, mixed in linear light; (G14) each weight squared before normalising, so
##               the strongest layer dominates as it does in the near shader, where a rock flank at
##               half rock weight is drawn mostly as rock) worked out at every ALBEDO_STRIDE-th sample
##               and resized up bilinearly (a quarter of the script work: in the editor-run game,
##               where the debugger slows threaded scripts most, this part took 5.3 s at full
##               resolution), then at full resolution a speckle of every scattered and promoted
##               thing's far_color over the texels it covers, so distant ground keeps its character
##               once small scatter has faded out (its visible_m). Coverage = SPECKLE_GAIN × the
##               thing's footprint on the ground (its mesh's width × scale) over a texel's area, at
##               most 1. Things are laid on in piece order, then record order.
##   far_normal  RG8: the ground normal's x and z (y rebuilt), from the heights with the same central
##               differences as StreamedMap.ground_mesh, so the 16 m far mesh shades like the 2 m near.
##
## Both have mipmaps and are saved in the map (StreamedMap.far_albedo_image, far_normal_image). Rows
## are made on the thread pool (bake time), each a pure function of its z, joined in order; the
## speckle is one pass in a fixed order, so the bytes never depend on `threads`.
## StreamedMap.use_far_textures hands them to both terrain materials.

const BakeThreads := preload("res://addons/worldbuilder/core/bake_threads.gd")
const SPECKLE_GAIN: float = 1.5
## Linear 0..1 -> sRGB byte, so rows don't call pow per sample.
const LUT_SIZE: int = 4096
const ALBEDO_STRIDE: int = 2

## Seconds per part of the last make (rows, speckle, images), for the bake's log line.
static var timings: Dictionary = {}


## Makes both images into the map. `colors` are the layers' far colours (sRGB, splat order).
static func make(map: StreamedMap, colors: PackedColorArray, threads: int = 4) -> void:
	var started := Time.get_ticks_usec()
	var n := map.samples()
	var linear := PackedFloat32Array()
	linear.resize(SurfaceLayers.MAX_LAYERS * 3)
	for k in mini(colors.size(), SurfaceLayers.MAX_LAYERS):
		var c := colors[k].srgb_to_linear()
		linear[k * 3] = c.r
		linear[k * 3 + 1] = c.g
		linear[k * 3 + 2] = c.b
	var lut := PackedByteArray()
	lut.resize(LUT_SIZE + 1)
	for i in LUT_SIZE + 1:
		lut[i] = roundi(Color(float(i) / LUT_SIZE, 0, 0).linear_to_srgb().r * 255.0)
	var planes: Array[PackedByteArray] = []
	for p in 2:
		planes.append(map.splat[p] if p < map.splat.size() else PackedByteArray())
	var count := maxi(threads, 1)
	@warning_ignore("integer_division")
	var coarse := (n - 1) / ALBEDO_STRIDE + 1
	var albedo_rows: Array = []
	albedo_rows.resize(coarse)
	var normal_rows: Array = []
	normal_rows.resize(n)
	var heights := map.heights
	var cell := map.cell
	BakeThreads.run(n, count, func(_k: int, j: int) -> void:
			if j < coarse:
				albedo_rows[j] = albedo_row(planes, j * ALBEDO_STRIDE, n, linear, lut, ALBEDO_STRIDE)
			normal_rows[j] = normal_row(heights, j, n, cell), "Worldbuilder far textures")
	var albedo := PackedByteArray()
	var normal := PackedByteArray()
	for j in coarse:
		albedo.append_array(albedo_rows[j])
	for j in n:
		normal.append_array(normal_rows[j])
	if coarse != n:
		var small := Image.create_from_data(coarse, coarse, false, Image.FORMAT_RGBA8, albedo)
		small.resize(n, n, Image.INTERPOLATE_BILINEAR)
		albedo = small.get_data()
	var rows_done := Time.get_ticks_usec()
	speckle(map, albedo)
	var speckled := Time.get_ticks_usec()
	map.far_albedo_image = Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, albedo)
	map.far_albedo_image.generate_mipmaps()
	map.far_normal_image = Image.create_from_data(n, n, false, Image.FORMAT_RG8, normal)
	map.far_normal_image.generate_mipmaps()
	timings = {"rows": (rows_done - started) / 1e6, "speckle": (speckled - rows_done) / 1e6,
			"images": (Time.get_ticks_usec() - speckled) / 1e6}


## Samples 0, stride, 2 × stride... of row j: 4 bytes each.
static func albedo_row(planes: Array[PackedByteArray], j: int, n: int, linear: PackedFloat32Array,
		lut: PackedByteArray, stride: int = 1) -> PackedByteArray:
	@warning_ignore("integer_division")
	var count := (n - 1) / stride + 1
	var row := PackedByteArray()
	row.resize(count * 4)
	var a: PackedByteArray = planes[0]
	var b: PackedByteArray = planes[1]
	if a.is_empty():
		a = PackedByteArray()
		a.resize(n * n * 4)
	var has_b := not b.is_empty()
	var start := j * n * 4
	var full := float(LUT_SIZE)
	for i in count:
		var at := start + i * stride * 4
		# Each weight is a byte; most samples have two or three layers, so skip the zeros. (G14) Weights
		# count squared, like the near shader's top-two height blend, where the strongest layer shows most.
		var r := 0.0
		var g := 0.0
		var bl := 0.0
		var total := 0
		var w := a[at]
		if w:
			r += w * w * linear[0]; g += w * w * linear[1]; bl += w * w * linear[2]; total += w * w
		w = a[at + 1]
		if w:
			r += w * w * linear[3]; g += w * w * linear[4]; bl += w * w * linear[5]; total += w * w
		w = a[at + 2]
		if w:
			r += w * w * linear[6]; g += w * w * linear[7]; bl += w * w * linear[8]; total += w * w
		w = a[at + 3]
		if w:
			r += w * w * linear[9]; g += w * w * linear[10]; bl += w * w * linear[11]; total += w * w
		if has_b:
			w = b[at]
			if w:
				r += w * w * linear[12]; g += w * w * linear[13]; bl += w * w * linear[14]; total += w * w
			w = b[at + 1]
			if w:
				r += w * w * linear[15]; g += w * w * linear[16]; bl += w * w * linear[17]; total += w * w
			w = b[at + 2]
			if w:
				r += w * w * linear[18]; g += w * w * linear[19]; bl += w * w * linear[20]; total += w * w
			w = b[at + 3]
			if w:
				r += w * w * linear[21]; g += w * w * linear[22]; bl += w * w * linear[23]; total += w * w
		var scale := full / maxi(total, 1)
		var o := i * 4
		row[o] = lut[mini(int(r * scale), LUT_SIZE)]
		row[o + 1] = lut[mini(int(g * scale), LUT_SIZE)]
		row[o + 2] = lut[mini(int(bl * scale), LUT_SIZE)]
		row[o + 3] = 255
	return row


## One row of the normal: 2 bytes a sample (x, z mapped from -1..1).
static func normal_row(h: PackedFloat32Array, j: int, n: int, cell: float) -> PackedByteArray:
	var row := PackedByteArray()
	row.resize(n * 2)
	var line := j * n
	var up := maxi(j - 1, 0) * n
	var down := mini(j + 1, n - 1) * n
	for i in n:
		var v := Vector3(h[line + maxi(i - 1, 0)] - h[line + mini(i + 1, n - 1)], 2.0 * cell, h[up + i] - h[down + i]).normalized()
		row[i * 2] = roundi((v.x * 0.5 + 0.5) * 255.0)
		row[i * 2 + 1] = roundi((v.z * 0.5 + 0.5) * 255.0)
	return row


## Lays every scattered and promoted thing's far colour over the texels it covers (see the header).
static func speckle(map: StreamedMap, albedo: PackedByteArray) -> void:
	var n := map.samples()
	var corner := map.corner()
	var cell := map.cell
	var widths := PackedFloat32Array()   # each kind's radius on the ground at scale 1
	var colors: Array[PackedInt32Array] = []
	for about in map.scatters:
		var box := about.mesh.get_aabb() if about.mesh else AABB(Vector3.ZERO, Vector3.ONE)
		widths.append(0.5 * maxf(box.size.x, box.size.z))
		var c := about.far_color
		colors.append(PackedInt32Array([c.r8, c.g8, c.b8]))
	for lists: Array in [map.scattered, map.promoted]:
		for index in lists.size():
			var numbers: PackedFloat32Array = lists[index]
			if numbers.is_empty():
				continue
			@warning_ignore("integer_division")
			var middle := map.piece_rect(Vector2i(index % map.pieces, index / map.pieces)).get_center()
			for k in range(0, numbers.size(), StreamedMap.SCATTER_NUMBERS):
				var kind := int(numbers[k])
				var radius := widths[kind] * numbers[k + 5]
				var fx := (middle.x + numbers[k + 1] - corner.x) / cell
				var fz := (middle.y + numbers[k + 3] - corner.y) / cell
				var col := colors[kind]
				if radius <= cell * 0.5:
					var cover := minf(SPECKLE_GAIN * PI * radius * radius / (cell * cell), 1.0)
					_lay(albedo, n, roundi(fx), roundi(fz), col, cover)
					continue
				var reach := radius / cell
				for z in range(floori(fz - reach), ceili(fz + reach) + 1):
					for x in range(floori(fx - reach), ceili(fx + reach) + 1):
						if Vector2(x - fx, z - fz).length() <= reach:
							_lay(albedo, n, x, z, col, minf(SPECKLE_GAIN, 1.0))


static func _lay(albedo: PackedByteArray, n: int, x: int, z: int, col: PackedInt32Array, cover: float) -> void:
	if x < 0 or z < 0 or x >= n or z >= n or cover <= 0.0:
		return
	var at := (z * n + x) * 4
	for c in 3:
		albedo[at + c] = roundi(lerpf(albedo[at + c], col[c], cover))
