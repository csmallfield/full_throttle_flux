extends Node
## A timestamp between two siblings (race_bench, RB_HITCH=1): _process runs in
## tree order, so the time between two marks is the subtree between them.
var bench: Node
var label := ""


func _process(_delta: float) -> void:
	bench._marks.append([label, Time.get_ticks_usec()])
