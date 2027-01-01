// The Drop's sea in a storm: the same water with STORM on. A shader of its own, so that the other weathers pay nothing for it.
shader_type spatial;
render_mode cull_back, specular_schlick_ggx;
#define STORM
#include "res://scenes/tracks/the_drop/land/sea/drop_sea.gdshaderinc"
