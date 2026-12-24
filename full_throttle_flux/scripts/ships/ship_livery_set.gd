@tool
extends Resource
class_name ShipLiverySet

## The liveries handed out to a grid of AI ships. Edit
## res://resources/ships/liveries/ai_liveries.tres to change the field.

@export var liveries: Array[ShipLivery] = []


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
