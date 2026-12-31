shader_type spatial;
// The land beyond The Drop's core map (blockout): snow, bare rock where it's steep. Colours as in recipes/the_drop/layers.json.

uniform vec3 snow : source_color = vec3(0.80, 0.84, 0.90);
uniform vec3 rock : source_color = vec3(0.17, 0.18, 0.20);
uniform vec2 steep = vec2(0.86, 0.74);   // normal.y where rock starts and where it's all rock

varying vec3 wnormal;

void vertex() {
	wnormal = NORMAL;
}

void fragment() {
	float r = smoothstep(steep.x, steep.y, normalize(wnormal).y);
	ALBEDO = mix(snow, rock, r);
	ROUGHNESS = 0.9;
	SPECULAR = 0.2;
}
