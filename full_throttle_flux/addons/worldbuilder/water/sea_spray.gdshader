// Spray off the open sea's crests (SeaSpray) and where waves beat on rocks (SeaBursts).
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, fog_disabled;     // the haze is worked out once for each piece
#include "res://addons/worldbuilder/water/sea_spray.gdshaderinc"
