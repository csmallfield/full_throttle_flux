// See-through water. Everything is in water_body.gdshaderinc.
shader_type spatial;
// It writes depth, so that a near fold of a channel hides a far one, and is drawn before every other see-through
// thing (WaterLook gives it a low render priority).
render_mode depth_draw_always, cull_disabled, specular_schlick_ggx;
#define WATER_CLEAR
#include "res://addons/worldbuilder/water/water_body.gdshaderinc"
