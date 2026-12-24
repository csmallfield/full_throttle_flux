@tool
extends Resource
class_name ShipLiverySet

## All paint schemes of one ship, found by its ship_id:
##     res://resources/ships/liveries/<ship_id>_liveries.tres
## To repaint a ship, set `livery` on its ShipRig, at any time.

const PATH := "res://resources/ships/liveries/%s_liveries.tres"

## The colours the ship comes in. The model scene uses the same one.
@export var standard: ShipLivery
## The alternatives. AI ships are dealt from these, never the standard one.
@export var liveries: Array[ShipLivery] = []


## The set of a ship, or null if it has none.
static func of(ship_id: String) -> ShipLiverySet:
	var path := PATH % ship_id
	return load(path) as ShipLiverySet if ResourceLoader.exists(path) else null


## The standard livery first, then the alternatives.
func all() -> Array[ShipLivery]:
	var out: Array[ShipLivery] = []
	if standard != null:
		out.append(standard)
	out.append_array(liveries)
	return out


## `count` liveries in random order, no repeats until the set runs out, and
## none that is `taken` (the player's).
func deal(count: int, taken: ShipLivery = null) -> Array[ShipLivery]:
	var pool: Array[ShipLivery] = []
	for l in liveries:
		if l != null and l != taken:
			pool.append(l)
	var out: Array[ShipLivery] = []
	if pool.is_empty():
		return out
	while out.size() < count:
		pool.shuffle()
		out.append_array(pool.slice(0, count - out.size()))
	return out
