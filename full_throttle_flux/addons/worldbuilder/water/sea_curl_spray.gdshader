// Spray off the lip of a plunging wave and from where it lands (SeaCurls). It's seen from near by, so its mist is torn far finer than the open sea's.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, fog_disabled;     // the haze is worked out once for each piece
#define SPRAY_CURL
#include "res://addons/worldbuilder/water/sea_spray.gdshaderinc"
