// Solid water, which the engine gives motion vectors and its own reflections. See water_body.gdshaderinc.
shader_type spatial;
render_mode cull_disabled, specular_schlick_ggx;
#include "res://addons/worldbuilder/water/water_body.gdshaderinc"
