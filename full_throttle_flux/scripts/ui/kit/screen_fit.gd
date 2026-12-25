class_name ScreenFit
## Places things laid out for 1920x1080 on a screen of any shape.
##
## The project stretches with "expand": the view is never smaller than
## 1920x1080, and grows sideways on 21:9 and 32:9 or in height on 16:10. So a
## 1920x1080 layout always fits; the question is only where the extra room goes.

const DESIGN := Vector2(1920, 1080)


## Puts `control` at `rect` (1920x1080 coordinates), tied to a point of the
## screen: (0, 0) top left, (0.5, 0) top centre, (1, 1) bottom right. A right
## hand label keeps its distance to the right edge however wide the screen is.
static func pin(control: Control, anchor: Vector2, rect: Rect2) -> void:
	control.anchor_left = anchor.x
	control.anchor_right = anchor.x
	control.anchor_top = anchor.y
	control.anchor_bottom = anchor.y
	var from := rect.position - anchor * DESIGN
	control.offset_left = from.x
	control.offset_top = from.y
	control.offset_right = from.x + rect.size.x
	control.offset_bottom = from.y + rect.size.y


## Keeps a CanvasLayer whose children sit at fixed 1920x1080 positions in the
## middle of the screen.
static func centre_layer(layer: CanvasLayer) -> void:
	var fit := func() -> void:
		layer.offset = (layer.get_viewport().get_visible_rect().size - DESIGN) / 2.0
	fit.call()
	layer.get_viewport().size_changed.connect(fit)
	layer.tree_exiting.connect(func() -> void: layer.get_viewport().size_changed.disconnect(fit))
