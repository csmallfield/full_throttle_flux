class_name FieldImage
extends RefCounted
## A grid of values laid on the ground and sampled bilinearly between pixel centres: baked image
## fields (G7, wrapping) and mask edits (G6, 0 outside the image) both use it. Plain data, read-only
## once made; GroundFields gives each bake thread its own copy (the array is shared copy-on-write).
##
## Pixel (i, j) has its centre at origin + ((i + 0.5), (j + 0.5)) * m_per_px; columns go +x, rows +z.
##   wrap = true    the image tiles forever (Noise Lab images are tileable): neighbours wrap around
##   wrap = false   0 outside the image; inside, clamped to the outer pixel centres
##   clamp = true   (G18, with wrap false) the outer pixels carry on forever outside the image instead
##                  of 0 (a heightmap that doesn't tile)
## cubic = true (G18): Catmull-Rom bicubic over the 4 x 4 nearest pixels instead of bilinear (smooth
## slopes from a heightmap; it passes through the pixel values and may overshoot them a little).
## The value read is lerp(...) / divisor, then, when given, levels (clamp((v - low) / (high - low), 0,
## 1)) and a units range (lerp(range_low, range_high, v)).
##
## Raw R16 files (G7's committed field images): little-endian unsigned 16-bit, row after row, no
## header; the size comes from the field's JSON. decode_r16 keeps each decoded file (by its sha256),
## so loading a recipe again costs nothing. Raw R32 (G18): little-endian 32-bit floats, normally 0..1
## like R16 (divisor 1), for heights whose range needs finer steps than 1/65535.

var width: int
var height: int
var values := PackedFloat32Array()
var divisor: float = 1.0
var m_per_px: float = 1.0
var origin := Vector2.ZERO
var wrap: bool = false
var clamp_outside: bool = false
var cubic: bool = false
var leveled: bool = false
var level_low: float = 0.0
var level_high: float = 1.0
var ranged: bool = false
var range_low: float = 0.0
var range_high: float = 1.0

static var _decoded: Dictionary = {}   ## sha256 of the bytes -> PackedFloat32Array


func sample(p: Vector2) -> float:
	var fx := (p.x - origin.x) / m_per_px - 0.5
	var fz := (p.y - origin.y) / m_per_px - 0.5
	var v: float
	if cubic:
		if not wrap and not clamp_outside and (fx < -0.5 or fz < -0.5 or fx > width - 0.5 or fz > height - 0.5):
			return 0.0
		v = _cubic(fx, fz) / divisor
	elif wrap:
		var i := floori(fx)
		var j := floori(fz)
		var tx := fx - i
		var tz := fz - j
		i = posmod(i, width)
		j = posmod(j, height)
		var i1 := (i + 1) % width
		var j1 := (j + 1) % height
		var top := lerpf(values[j * width + i], values[j * width + i1], tx)
		var bottom := lerpf(values[j1 * width + i], values[j1 * width + i1], tx)
		v = lerpf(top, bottom, tz) / divisor
	else:
		if not clamp_outside and (fx < -0.5 or fz < -0.5 or fx > width - 0.5 or fz > height - 0.5):
			return 0.0
		fx = clampf(fx, 0.0, width - 1.0)
		fz = clampf(fz, 0.0, height - 1.0)
		var i := mini(int(fx), width - 2) if width > 1 else 0
		var j := mini(int(fz), height - 2) if height > 1 else 0
		var tx := fx - i
		var tz := fz - j
		var i1 := mini(i + 1, width - 1)
		var j1 := mini(j + 1, height - 1)
		var top := lerpf(values[j * width + i], values[j * width + i1], tx)
		var bottom := lerpf(values[j1 * width + i], values[j1 * width + i1], tx)
		v = lerpf(top, bottom, tz) / divisor
	if leveled:
		v = clampf((v - level_low) / (level_high - level_low), 0.0, 1.0)
	if ranged:
		v = lerpf(range_low, range_high, v)
	return v


## Catmull-Rom over the 4 x 4 pixels around (fx, fz) in pixel units (centres at whole numbers),
## neighbours wrapped or clamped to the image.
func _cubic(fx: float, fz: float) -> float:
	var i := floori(fx)
	var j := floori(fz)
	var t := fx - i
	var t2 := t * t
	var t3 := t2 * t
	var x0 := 0.5 * (-t3 + 2.0 * t2 - t)
	var x1 := 0.5 * (3.0 * t3 - 5.0 * t2 + 2.0)
	var x2 := 0.5 * (-3.0 * t3 + 4.0 * t2 + t)
	var x3 := 0.5 * (t3 - t2)
	t = fz - j
	t2 = t * t
	t3 = t2 * t
	var z0 := 0.5 * (-t3 + 2.0 * t2 - t)
	var z1 := 0.5 * (3.0 * t3 - 5.0 * t2 + 2.0)
	var z2 := 0.5 * (-3.0 * t3 + 4.0 * t2 + t)
	var z3 := 0.5 * (t3 - t2)
	var c0: int
	var c1: int
	var c2: int
	var c3: int
	var r0: int
	var r1: int
	var r2: int
	var r3: int
	if wrap:
		c0 = posmod(i - 1, width)
		c1 = posmod(i, width)
		c2 = posmod(i + 1, width)
		c3 = posmod(i + 2, width)
		r0 = posmod(j - 1, height) * width
		r1 = posmod(j, height) * width
		r2 = posmod(j + 1, height) * width
		r3 = posmod(j + 2, height) * width
	else:
		c0 = clampi(i - 1, 0, width - 1)
		c1 = clampi(i, 0, width - 1)
		c2 = clampi(i + 1, 0, width - 1)
		c3 = clampi(i + 2, 0, width - 1)
		r0 = clampi(j - 1, 0, height - 1) * width
		r1 = clampi(j, 0, height - 1) * width
		r2 = clampi(j + 1, 0, height - 1) * width
		r3 = clampi(j + 2, 0, height - 1) * width
	var a := z0 * (x0 * values[r0 + c0] + x1 * values[r0 + c1] + x2 * values[r0 + c2] + x3 * values[r0 + c3])
	a += z1 * (x0 * values[r1 + c0] + x1 * values[r1 + c1] + x2 * values[r1 + c2] + x3 * values[r1 + c3])
	a += z2 * (x0 * values[r2 + c0] + x1 * values[r2 + c1] + x2 * values[r2 + c2] + x3 * values[r2 + c3])
	return a + z3 * (x0 * values[r3 + c0] + x1 * values[r3 + c1] + x2 * values[r3 + c2] + x3 * values[r3 + c3])


## A copy with its own object, for one bake thread (the values are shared until written, never).
func copy() -> FieldImage:
	var c := FieldImage.new()
	c.width = width
	c.height = height
	c.values = values
	c.divisor = divisor
	c.m_per_px = m_per_px
	c.origin = origin
	c.wrap = wrap
	c.clamp_outside = clamp_outside
	c.cubic = cubic
	c.leveled = leveled
	c.level_low = level_low
	c.level_high = level_high
	c.ranged = ranged
	c.range_low = range_low
	c.range_high = range_high
	return c


## Bytes (L8, one per pixel) as values 0..255 (divisor 255).
static func from_bytes(bytes: PackedByteArray) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(bytes.size())
	for k in bytes.size():
		out[k] = bytes[k]
	return out


## A raw little-endian R16 file's bytes as values 0..65535 (divisor 65535). Decoded once per
## distinct content; call from one thread at a time (recipes load on the main thread).
static func decode_r16(bytes: PackedByteArray) -> PackedFloat32Array:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	var key := ctx.finish().hex_encode()
	if _decoded.has(key):
		return _decoded[key]
	var n := bytes.size() / 2
	var out := PackedFloat32Array()
	out.resize(n)
	for k in n:
		out[k] = bytes.decode_u16(k * 2)
	_decoded[key] = out
	return out


## (G18) A raw little-endian R32 (float) file's bytes as values (divisor 1). Cached like decode_r16.
static func decode_r32(bytes: PackedByteArray) -> PackedFloat32Array:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	var key := "r32" + ctx.finish().hex_encode()
	if _decoded.has(key):
		return _decoded[key]
	var out := bytes.to_float32_array()
	_decoded[key] = out
	return out


## Values 0..1 as raw R16 bytes (the field baker and tests write these).
static func encode_r16(unit_values: PackedFloat32Array) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(unit_values.size() * 2)
	for k in unit_values.size():
		out.encode_u16(k * 2, clampi(roundi(unit_values[k] * 65535.0), 0, 65535))
	return out
