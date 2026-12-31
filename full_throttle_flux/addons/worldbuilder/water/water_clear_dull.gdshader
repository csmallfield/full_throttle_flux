// water_clear.gdshader for the sea under a dark sky (WaterLook.dull): it looks up no shadows, which nobody would see there and which cost a fifth of all the sea costs.
shader_type spatial;
render_mode depth_draw_always, cull_disabled, specular_schlick_ggx, shadows_disabled;
#define WATER_CLEAR
#define WATER_DULL
#include "res://addons/worldbuilder/water/water_body.gdshaderinc"
