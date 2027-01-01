// The lip of a plunging wave (SeaCurls): a strip of mesh laid over the crest and front of the sea's wave, with the sea's own shader, so that its
// edges are the sea. UV.x: along the crest, 0..1, UV.y: across it, from behind the crest over the lip, back under it and down the face.
shader_type spatial;
render_mode depth_draw_always, cull_disabled, specular_schlick_ggx, shadows_disabled;
#define WATER_CLEAR
#define WATER_DULL
#define WATER_CURL
#include "res://addons/worldbuilder/water/water_body.gdshaderinc"
