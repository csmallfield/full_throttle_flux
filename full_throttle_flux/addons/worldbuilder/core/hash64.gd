class_name Hash64
## The only randomness in a bake: SplitMix64 (Vigna) over a documented layout of 64-bit words.
## Same inputs give the same bits on any thread, in any order. Heights don't use it (their noise is
## analytic); rules use `channel()` from G3. Test vectors: tests/hash64_test.gd, made with an
## independent Python implementation.
##
## GDScript ints are signed 64-bit and wrap on overflow, so the arithmetic is the unsigned one;
## logical right shifts mask off the sign bits (`_shr`). Hex shown to people is unsigned.
##
## Layout (all words are 64-bit, two's complement):
##   fmix(z)        SplitMix64's output function: z ^= z>>>30; z *= 0xBF58476D1CE4E5B9;
##                  z ^= z>>>27; z *= 0x94D049BB133111EB; z ^= z>>>31
##   next(state)    state += 0x9E3779B97F4A7C15; output fmix(state)      (plain SplitMix64)
##   absorb(h, w)   fmix((h ^ w) + 0x9E3779B97F4A7C15)
##   int            the int itself (negative ints are their two's complement)
##   float          its IEEE-754 double bits; -0.0 counts as 0.0
##   string         byte length (UTF-8), then the bytes 8 at a time as little-endian words, the last
##                  one padded with zero bytes
##   Vector2i       x, then y
##   channel(seed, rule_id, cell, index, channel)
##                  h = seed; absorb rule_id (string), cell.x, cell.y, index, channel
##   as a float     (h >>> 11) * 2^-53, in [0, 1)
##   instance_id(seed, rule_id, cell, index, parent)
##                  h = seed; absorb rule_id (string), cell.x, cell.y, index, parent (string)
##                  (G3: the scatter instance ID, printed g_<rule>_<id_hex>)

const GOLDEN: int = -7046029254386353131    ## 0x9E3779B97F4A7C15
const MUL1: int = -4658895280553007687      ## 0xBF58476D1CE4E5B9
const MUL2: int = -7723592293110705685      ## 0x94D049BB133111EB
## What is left after a logical shift by 31, 30, 27 and 11. fmix is written out where bakes call it most
## (absorb, channel_from): every GDScript call touches a counter on its script that all threads share, so
## ten small calls a draw kept eight threads from being faster than four.
const LOW33: int = 0x1FFFFFFFF
const LOW34: int = 0x3FFFFFFFF
const LOW37: int = 0x1FFFFFFFFF
const LOW53: int = 0x1FFFFFFFFFFFFF


## Logical (unsigned) right shift.
static func _shr(z: int, bits: int) -> int:
	return (z >> bits) & ((1 << (64 - bits)) - 1)


static func fmix(z: int) -> int:
	z = (z ^ ((z >> 30) & LOW34)) * MUL1
	z = (z ^ ((z >> 27) & LOW37)) * MUL2
	return z ^ ((z >> 31) & LOW33)


## The first `count` outputs of plain SplitMix64 from `seed`.
static func sequence(seed: int, count: int) -> PackedInt64Array:
	var out := PackedInt64Array()
	var state := seed
	for i in count:
		state += GOLDEN
		out.append(fmix(state))
	return out


static func absorb(h: int, word: int) -> int:
	var z := (h ^ word) + GOLDEN
	z = (z ^ ((z >> 30) & LOW34)) * MUL1
	z = (z ^ ((z >> 27) & LOW37)) * MUL2
	return z ^ ((z >> 31) & LOW33)


static func absorb_float(h: int, value: float) -> int:
	if value == 0.0:
		value = 0.0
	var bytes := PackedFloat64Array([value]).to_byte_array()
	return absorb(h, bytes.decode_s64(0))


static func absorb_string(h: int, text: String) -> int:
	var bytes := text.to_utf8_buffer()
	h = absorb(h, bytes.size())
	var i := 0
	while i < bytes.size():
		var chunk := bytes.slice(i, i + 8)
		chunk.resize(8)   # pads with zeros
		h = absorb(h, chunk.decode_s64(0))
		i += 8
	return h


## The hash of one candidate's channel, as a 64-bit int.
static func channel_int(seed: int, rule_id: String, cell: Vector2i, index: int, channel_number: int) -> int:
	var h := absorb_string(seed, rule_id)
	h = absorb(h, cell.x)
	h = absorb(h, cell.y)
	h = absorb(h, index)
	return absorb(h, channel_number)


## The rule's part of every channel and ID: the seed with the rule ID absorbed. Work it out once
## per rule, then `channel_from(prefix, ...)` gives exactly `channel(seed, rule_id, ...)`.
static func rule_prefix(seed: int, rule_id: String) -> int:
	return absorb_string(seed, rule_id)


## `cell_prefix` is `rule_prefix` with cell.x and cell.y absorbed (see `cell_prefix`).
## The same as to_unit(absorb(absorb(cell_hash, index), channel_number)).
static func channel_from(cell_hash: int, index: int, channel_number: int) -> float:
	var z := (cell_hash ^ index) + GOLDEN
	z = (z ^ ((z >> 30) & LOW34)) * MUL1
	z = (z ^ ((z >> 27) & LOW37)) * MUL2
	z = ((z ^ ((z >> 31) & LOW33)) ^ channel_number) + GOLDEN
	z = (z ^ ((z >> 30) & LOW34)) * MUL1
	z = (z ^ ((z >> 27) & LOW37)) * MUL2
	z = z ^ ((z >> 31) & LOW33)
	return float((z >> 11) & LOW53) / 9007199254740992.0   # 2^53


static func cell_prefix(rule_hash: int, cell: Vector2i) -> int:
	return absorb(absorb(rule_hash, cell.x), cell.y)


## A scatter instance's ID hash: seed, rule ID, lattice cell, slot index and parent ID ("" for none).
## Not the generator version or the recipe hash, so unchanged candidates keep their IDs.
static func instance_id(seed: int, rule_id: String, cell: Vector2i, index: int, parent: String = "") -> int:
	return absorb_string(absorb(cell_prefix(rule_prefix(seed, rule_id), cell), index), parent)


## The same, as a float in [0, 1).
static func channel(seed: int, rule_id: String, cell: Vector2i, index: int, channel_number: int) -> float:
	return to_unit(channel_int(seed, rule_id, cell, index, channel_number))


static func to_unit(h: int) -> float:
	return float(_shr(h, 11)) / 9007199254740992.0   # 2^53


## Sixteen lowercase hex digits of the unsigned value.
static func id_hex(h: int) -> String:
	return "%08x%08x" % [_shr(h, 32), h & 0xFFFFFFFF]
