// The view from under water: two pictures over the whole screen, drawn last, while the camera is in water or just over it (WaterUnder).
//   water_under_dim.gdshader    multiplies: what's far away under water loses its light, the red first, and the bed gets less of it
//                               the deeper it lies, gathered into moving lines where it's shallow
//   water_under_haze.gdshader   adds: the light the water in between sends back
//
// Each pixel asks whether its own ray starts under water, so with the camera half in there's one clean line across the picture. The
// surface round the camera is taken as a tilted plane; only the water's own mesh shows its waves.

uniform vec3 clear_per_m = vec3(0.66, 0.79, 0.77);          // these as in water_body.gdshaderinc, from the material of the water the camera is in
uniform vec3 deep_color : source_color = vec3(0.035, 0.085, 0.095);
uniform float murk = 1.0;
uniform float cloudy = 1.0;
uniform float caustics = 1.0;
uniform vec4 sun = vec4(0.0, 1.0, 0.0, 0.0);
uniform vec3 land_light = vec3(0.0);
uniform vec4 land_haze = vec4(0.0);
uniform vec3 surface = vec3(0.0);        // the water's height at the camera, and how much it rises along x and z
uniform sampler2D ripple_tex : hint_default_black, repeat_enable, filter_linear_mipmap;
uniform sampler2D depth_tex : hint_depth_texture, repeat_disable, filter_nearest;

struct Ray {
	vec3 way;        // in the world
	float over;      // metres of water over where it starts: below 0, it starts in the air
	float metres;    // how far it goes through water
	bool to_bed;     // whether something solid ends it there
	vec3 hit;
};

Ray ray_at(vec2 uv, mat4 to_view, mat4 to_world, vec3 eye) {
	Ray ray;
	float depth = textureLod(depth_tex, uv, 0.0).r;
	vec4 near = to_view * vec4(uv * 2.0 - 1.0, 1.0, 1.0);
	vec3 start = near.xyz / near.w;
	vec3 toward = normalize(start);
	float most = 1e4;
	if (depth > 0.0) {
		vec4 p = to_view * vec4(uv * 2.0 - 1.0, depth, 1.0);
		most = length(p.xyz / p.w);
	}
	ray.way = (to_world * vec4(toward, 0.0)).xyz;
	vec3 from = ray.way * length(start);
	ray.over = surface.x + dot(surface.yz, from.xz) - eye.y - from.y;
	float climb = ray.way.y - dot(surface.yz, ray.way.xz);
	float out_m = climb > 1e-4 ? max(ray.over, 0.0) / climb : 1e5;
	ray.to_bed = most < out_m;
	ray.metres = min(most, out_m);
	ray.hit = eye + ray.way * ray.metres;
	return ray;
}

vec3 left_after(float metres) {
	return pow(clear_per_m, vec3(min(metres * murk * cloudy, 60.0)));
}
