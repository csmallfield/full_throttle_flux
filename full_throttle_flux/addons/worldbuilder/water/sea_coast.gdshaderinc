// What the sea does at its shore, for the sea itself (sea_waves.gdshaderinc) and for the ground it runs up (terrain_body.gdshaderinc).
// SeaWaves fills the uniforms and works out the same on the CPU. Needs gust_noise (gusts.gdshaderinc). Keep to one plain statement a line
// above the marker: tests/sea_test.gd turns it into GDScript.

const float SEA_PERIOD = 8.5;      // seconds between two waves at the coast
const float SEA_TURN = 6.28318530718;

group_uniforms sea;
uniform vec2 sea_beat = vec2(0.0);   // the waves at the coast: the part of the period gone by, and how many have come (0..1023)
uniform vec2 sea_coast = vec2(0.0);  // how high they are far out: from the swell, and from the wind with much open water, metres
uniform float sea_surf = 0.0;        // how big the surf is, 0: as on a quiet day, 1: a storm's
uniform vec2 sea_sets = vec2(0.0);   // (Full Throttle Flux) SeaWaves.uneven: 0..1 how unlike each other the coast's waves are, and how patchily the open sea breaks
uniform sampler2D sea_open_a : hint_default_white, repeat_disable, filter_linear;   // open water upwind for eight winds
uniform sampler2D sea_open_b : hint_default_white, repeat_disable, filter_linear;
uniform vec3 sea_open_at = vec3(0.0, 0.0, 1.0);   // the pictures' corner x, z and width, as sea_at
uniform vec4 sea_wind_a = vec4(0.0);   // how much each of the eight counts, for the wind and for the swell
uniform vec4 sea_wind_b = vec4(0.0);
uniform vec4 sea_swell_a = vec4(0.0);
uniform vec4 sea_swell_b = vec4(0.0);

// How high the coast's waves are before they feel the ground. `open`: metres of open water, `swell`: the swell's share 0..1.
float sea_high(float open, float swell) {
	float blown = sea_coast.y * open / (open + 600.0);
	float rolled = sea_coast.x * swell;
	return sqrt(rolled * rolled + blown * blown);
}

// How far a usual wave runs up the shore, metres over the sea. High waves have lost much of themselves on the way in.
float sea_run_up(float high) {
	return 0.32 * high * mix(1.0, 0.62, smoothstep(1.5, 5.5, high));
}

// How much steeper its front is than its back, 0..1: the shallower, the more.
float sea_front(float depth, float high) {
	return mix(0.72, 0.9, smoothstep(0.0, 0.5, sea_surf)) * (1.0 - smoothstep(0.8, 3.5, depth / (high + 0.05)));
}

// The coast's wave at a place as an angle: it rises through the middle at 0, a whole turn is the next wave. `arrive`: seconds to the shore.
float sea_angle(vec2 xz, float depth, float arrive, float high) {
	float turns = sea_beat.x + arrive / SEA_PERIOD + 0.55 * (gust_noise(xz / 150.0 + vec2(7.3, 1.9)) - 0.5);
	if (sea_sets.x > 0.0) {
		turns += sea_sets.x * 0.34 * (gust_noise(xz / 47.0 + vec2(2.7, 5.1)) - 0.5);
	}
	float lean = sea_front(depth, high);
	return turns * SEA_TURN + lean * sin(turns * SEA_TURN);
}

// How high wave `number` (a whole one) is there, 1 being usual.
float sea_size(vec2 xz, float number) {
	float counted = mod(number, 1024.0);
	float usual = mix(0.4, 1.3, gust_noise(xz / 75.0 + vec2(counted * 7.31, counted * 3.17)));
	if (sea_sets.x <= 0.0) {
		return usual;
	}
	// crests of a limited length, and after a few small waves some large ones
	float one = gust_noise(xz / 41.0 + vec2(counted * 5.23, counted * 9.71));
	return mix(usual, mix(0.12, 1.3, smoothstep(0.26, 0.66, one)) * mix(0.62, 1.0, gust_noise(vec2(counted * 0.37, 4.5))), sea_sets.x);
}

// Where the water last ran up dry land to. x: metres over the sea's level, y: how many seconds ago.
vec2 sea_swash(vec2 xz, float arrive, float high) {
	float waves = sea_angle(xz, 0.0, arrive, high) / SEA_TURN + 0.25;
	float since = fract(waves + 0.5);
	float number = floor(waves - 0.5) + sea_beat.y;
	return vec2(sea_run_up(high) * (sea_size(xz, number) - 0.29), since * SEA_PERIOD);
}

// --- from here on only the shader ---

// x: metres of open water for the wind's waves, y: 0..1 how much of the swell comes here.
vec2 sea_shelter(vec2 xz) {
	vec2 uv = (xz - sea_open_at.xy) / sea_open_at.z;
	vec4 a = texture(sea_open_a, uv);
	vec4 b = texture(sea_open_b, uv);
	float blown = dot(a, sea_wind_a) + dot(b, sea_wind_b);
	float rolled = dot(a, sea_swell_a) + dot(b, sea_swell_b);
	return vec2(blown * blown * 4000.0, mix(0.05, 1.0, smoothstep(0.4, 0.92, rolled)));
}
