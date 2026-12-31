class_name ScatterRecord
extends RefCounted
## One placed instance while a bake runs (G4): what parent queries (`GroundFields.query`) and
## influence read. The map itself keeps only the six numbers and the ID (StreamedMap.scattered and
## scatter_ids); records exist only during a bake.

var id: String           ## g_<rule>_<16 hex>
var hash: int            ## The ID's 64-bit hash.
var rule: String         ## The rule that placed it.
var kind: int            ## Index into StreamedMap.scatters.
var position: Vector2    ## World XZ.
var turn: float
var scale: float
var sink: float          ## Metres at scale 1.
var radius: float        ## Footprint radius in metres (the asset's footprint_radius_m times scale).
var cell: Vector2i       ## The lattice cell it came from (a child keeps its parent's).
var parent: String       ## The parent's ID, or "" for a primary or lattice record.
var tags: PackedStringArray   ## The asset's tags, then the rule ID (so a query can ask for either).
