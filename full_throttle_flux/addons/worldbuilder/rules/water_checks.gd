class_name WaterChecks
## Checks recipe.json's optional `water` block and fills `recipe.water` (WaterSolve reads it). Every
## problem goes into the recipe's `errors` as "<file>: <key path>: <what's wrong>". Without the block a
## recipe has no water, nothing is solved and the water_* fields don't exist.
##
##   sea_level_m      the sea's height. Only water joined to the map's edge is sea. Left out: no sea
##   rain_mm          rain in a year: one number, or a field with a dry and a wet end:
##                    {"field": "moisture", "smoothstep": [0.2, 0.8], "mm": [600, 2000]} (smoothstep may be
##                    left out: 0 to 1). The field is a noise, a baked image or a mask, not a derived field
##                    (those are worked out from the ground after the water)
##   runoff           the share of the rain that reaches the channels, 0..1 (plants and the ground take the
##                    rest). Default 0.6
##   evaporation_mm   what open water loses in a year, into the air and the ground. Default 600. A basin
##                    whose catchment can't keep up with it stands part full, without an outlet
##   smallest_m2      standing water smaller than this is left out: the flow just crosses the hollow. Default 400
##   shallowest_m     so is standing water that's nowhere this deep. Default 0.3
##   deepest_m        how deep standing water may be (not the sea). The level and the outlet stay; the BED is
##                    raised to level - deepest_m at its deepest, keeping its shape (WaterCarver). Left out: no cap
##   channels         {from_ha, width, depth, speed}:
##     from_ha        a channel starts where this much land drains to one place. Default 3
##     width, depth   {"at_1_m3s": metres at a mean flow of 1 m3/s, "power": p}: size = a * flow^p
##     speed          {"at_1_m3s": m/s at 1 m3/s on a 1 % slope, "power": p, "slope_power": s}
##                    The sizes are estimates: the powers are the usual shape of such curves, and the numbers
##                    are to be tuned by eye. Defaults 12 and 0.5, 0.6 and 0.4, 1 and 0.1 and 0.3
##   shores           optional, how the land meets water (WaterShores): {"sea": {...}, "standing": {...}}, each with any of
##     slope, width_m               a gentle shore rises this steeply (metres per metre) for this far, then ever more until it meets the land. 0.12, 12
##     slope_under, width_under_m   the same for the bed, going out. 0.08, 18
##     steep          [from, to]: land that rises less than `from` behind the shore (metres per metre) gets the gentle shore, over `to` none. [0.18, 0.4]
##     land_round     [from, to]: the share of land within 60 m of the shore: below `from` (a headland) no gentle shore, over
##                    `to` (a bay) all of it. [0, 0]: everywhere
##     broken_m       where it isn't gentle the edge is made steeper and uneven, by up to this much. 0
##                    The waterline itself never moves. Left out: the shore stays as the land has it
##   look             optional, how it's drawn (the uniforms of water_body.gdshaderinc by name):
##     clear_per_m    [red, green, blue] the share of the light left after a metre of water, above 0 and under 1 each
##     deep_color     [red, green, blue] 0..1, what deep water sends back
##     smooth_water   roughness when calm, 0..0.5
##     ripple         the strength of its ripples, 0..3
##     foam_amount    how much white water, 0..2 (1 as worked out from steepness, falls and stones)
##     cloudy         1 as clear_per_m says, 2 twice as cloudy; 0..8
##     sea            {swell_m: the swell's height out at sea in a strong breeze, 0..4 (1); wind_waves: times the height of
##                    the wind's own waves, 0..3 (1); choppiness: how sharp crests are, 0..2 (1.35); whitecaps: 0..3 (1);
##                    foam_lasts: times how long their foam lingers, 0..3 (1); drama: all that makes a sea wild together, 0 tame,
##                    1 as built, 1.5 more still (1); curls: how many of the big waves at steep beaches plunge, 0..1 (0.5)}. How high the wind's waves get is in SeaWaves.WEATHER
##     wet            {film_s: how many seconds ground stays shiny after water has left it, 1..120 (12); damp_s: how many it then
##                    stays dark, 5..3600 (180)}. Hollows take longer, what stands out dries first (WetMap)
##     standing       a list of kinds of lakes and ponds, each {up_to_m2, above_m, below_m (all optional: its area and
##                    the height of its water), and any of clear_per_m, deep_color, smooth_water, ripple, cloudy}. A body is
##                    the first kind it fits, and what a kind leaves out is as above

const LOOK := {"clear_per_m": [0.001, 0.999], "deep_color": [0.0, 1.0], "smooth_water": [0.0, 0.5], "ripple": [0.0, 3.0], "foam_amount": [0.0, 2.0],
		"cloudy": [0.0, 8.0]}   ## each with its range
const SEA := {"swell_m": [0.0, 4.0], "wind_waves": [0.0, 3.0], "choppiness": [0.0, 2.0], "whitecaps": [0.0, 3.0], "foam_lasts": [0.0, 3.0], "drama": [0.0, 1.5], "curls": [0.0, 1.0]}   ## each with its range
const WET := {"film_s": [1.0, 120.0], "damp_s": [5.0, 3600.0]}
const SEA_NAMES := {"wind_waves": "height", "choppiness": "choppy", "whitecaps": "foam"}   ## what SeaWaves calls them
const STANDING: Array[String] = ["up_to_m2", "above_m", "below_m"]   ## what picks a kind of standing water
const KEYS: Array[String] = ["sea_level_m", "rain_mm", "runoff", "evaporation_mm", "smallest_m2", "shallowest_m",
		"deepest_m", "channels", "look", "shores"]
const DEFAULTS := {"runoff": 0.6, "evaporation_mm": 600.0, "smallest_m2": 400.0, "shallowest_m": 0.3}
const CHANNELS := {"from_ha": 3.0, "width": {"at_1_m3s": 12.0, "power": 0.5}, "depth": {"at_1_m3s": 0.6, "power": 0.4},
		"speed": {"at_1_m3s": 1.0, "power": 0.1, "slope_power": 0.3}}
## What rules, layers and derived fields may read by name in a recipe with water, and the units.
const FIELDS := {"water_depth": "m", "water_distance": "m", "water_speed": "", "above_water": "m", "near_sea": "", "shore_gentle": ""}
const SHORES := {"slope": [0.02, 1.0], "width_m": [0.0, 30.0], "slope_under": [0.02, 1.0], "width_under_m": [0.0, 40.0], "broken_m": [0.0, 6.0]}   ## each with its range
const SHORE_DEFAULTS := {"slope": 0.12, "width_m": 12.0, "slope_under": 0.08, "width_under_m": 18.0, "broken_m": 0.0, "steep": [0.18, 0.4], "land_round": [0.0, 0.0]}


## `fields`: the names `rain_mm` may read (noises, baked images and masks).
static func check(r: GroundRecipe, source: String, fields: Dictionary) -> void:
	if not r.data.has("water"):
		return
	r._source = source
	var before := r.errors.size()
	for field_name: String in FIELDS:
		if fields.has(field_name):
			r._fail("fields.%s" % field_name, "'%s' is built in when a recipe has water; pick another name" % field_name)
	var water: Variant = r.data.water
	if not water is Dictionary:
		r._fail("water", "must be an object")
		return
	r._only_keys(water, "water", KEYS)
	var made: Dictionary = DEFAULTS.merged(water, true)
	if made.has("sea_level_m"):
		r._number(made, "sea_level_m", "water")
	_rain(r, made.get("rain_mm"), fields)
	if r._number(made, "runoff", "water", 0.0) > 1.0:
		r._fail("water.runoff", "must be 0 to 1")
	for key: String in ["evaporation_mm", "smallest_m2", "shallowest_m"]:
		r._number(made, key, "water", 0.0)
	if made.has("deepest_m"):
		r._number(made, "deepest_m", "water", 0.1)
	_look(r, made.get("look", {}))
	_shores(r, made)
	var channels: Variant = made.get("channels", {})
	if not channels is Dictionary:
		r._fail("water.channels", "must be an object")
		return
	r._only_keys(channels, "water.channels", CHANNELS.keys())
	channels = CHANNELS.merged(channels, true)
	r._number(channels, "from_ha", "water.channels", 0.01)
	for key: String in ["width", "depth", "speed"]:
		var path := "water.channels." + key
		if not channels[key] is Dictionary:
			r._fail(path, "must be {%s}" % ", ".join(CHANNELS[key].keys()))
			continue
		r._only_keys(channels[key], path, CHANNELS[key].keys())
		r._number(channels[key], "at_1_m3s", path, 0.001)
		for power: String in CHANNELS[key]:
			if power != "at_1_m3s":
				r._number(channels[key], power, path, 0.0)
	made.channels = channels
	if r.errors.size() == before:
		r.water = made


static func _shores(r: GroundRecipe, water: Dictionary) -> void:
	if not water.has("shores"):
		return
	if not water.shores is Dictionary:
		r._fail("water.shores", "must be an object")
		return
	r._only_keys(water.shores, "water.shores", ["sea", "standing"])
	var made := {}
	for kind: String in water.shores:
		var path := "water.shores." + kind
		if not water.shores[kind] is Dictionary:
			r._fail(path, "must be an object")
			continue
		var about: Dictionary = water.shores[kind]
		r._only_keys(about, path, SHORE_DEFAULTS.keys())
		for key: String in SHORES:
			if about.has(key) and (not GroundRecipe._is_finite_number(about[key]) or float(about[key]) < SHORES[key][0] or float(about[key]) > SHORES[key][1]):
				r._fail(path + "." + key, "must be a number from %s to %s" % SHORES[key])
		for key: String in ["steep", "land_round"]:
			if about.has(key):
				r._pair(about, key, path, true)
		made[kind] = SHORE_DEFAULTS.merged(about, true)
	water.shores = made


static func _look(r: GroundRecipe, look: Variant) -> void:
	if not look is Dictionary:
		r._fail("water.look", "must be an object")
		return
	r._only_keys(look, "water.look", LOOK.keys() + ["standing", "sea", "wet"])
	_look_values(r, look, "water.look")
	for part: Array in [["sea", SEA], ["wet", WET]]:
		if not look.has(part[0]):
			continue
		var path := "water.look." + String(part[0])
		var given: Variant = look[part[0]]
		var ranges: Dictionary = part[1]
		if not given is Dictionary:
			r._fail(path, "must be an object")
			continue
		r._only_keys(given, path, ranges.keys())
		for key: String in ranges:
			if given.has(key) and (not GroundRecipe._is_finite_number(given[key]) or float(given[key]) < ranges[key][0] or float(given[key]) > ranges[key][1]):
				r._fail(path + "." + key, "must be a number from %s to %s" % ranges[key])
	if not look.has("standing"):
		return
	if not look.standing is Array:
		r._fail("water.look.standing", "must be a list")
		return
	for i: int in look.standing.size():
		var path := "water.look.standing[%d]" % i
		if not look.standing[i] is Dictionary:
			r._fail(path, "must be an object")
			continue
		r._only_keys(look.standing[i], path, LOOK.keys() + STANDING)
		for key in STANDING:
			if look.standing[i].has(key):
				r._number(look.standing[i], key, path)
		_look_values(r, look.standing[i], path)


static func _look_values(r: GroundRecipe, look: Dictionary, path: String) -> void:
	for key: String in LOOK:
		if not look.has(key):
			continue
		var three := key in ["clear_per_m", "deep_color"]
		var values: Array = look[key] if three and look[key] is Array else [look[key]]
		if values.size() != (3 if three else 1) or values.any(func(v: Variant) -> bool:
				return not GroundRecipe._is_finite_number(v) or float(v) < LOOK[key][0] or float(v) > LOOK[key][1]):
			r._fail(path + "." + key, "must be %s from %s to %s" % ["three numbers" if three else "a number", LOOK[key][0], LOOK[key][1]])


static func _rain(r: GroundRecipe, rain: Variant, fields: Dictionary) -> void:
	if not rain is Dictionary:
		r._number(r.data.water, "rain_mm", "water", 0.0)
		return
	r._only_keys(rain, "water.rain_mm", ["field", "smoothstep", "mm"])
	if not rain.get("field") is String or not fields.has(rain.field):
		r._fail("water.rain_mm.field", "no field called %s (fields: %s)" % [JSON.stringify(rain.get("field")), ", ".join(fields.keys())])
	elif fields[rain.field] is Dictionary and fields[rain.field].has("derived"):
		r._fail("water.rain_mm.field", "'%s' is worked out from the ground after the water; use a noise, an image or a mask" % rain.field)
	if rain.has("smoothstep"):
		r._pair(rain, "smoothstep", "water.rain_mm", true)
	var mm: Variant = rain.get("mm")
	if not mm is Array or mm.size() != 2 or not GroundRecipe._is_finite_number(mm[0]) or not GroundRecipe._is_finite_number(mm[1]) \
			or minf(float(mm[0]), float(mm[1])) < 0.0:
		r._fail("water.rain_mm.mm", "required: [dry, wet], two numbers of 0 or more")
