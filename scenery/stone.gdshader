shader_type spatial;

uniform sampler2D granite : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D fissures : hint_normal, filter_linear_mipmap, repeat_enable;
varying vec3 coordinates;
varying vec3 local_normal;

void vertex() {
	coordinates = VERTEX * 2.1;
	local_normal = NORMAL;
}

void fragment() {
	// Blend chipped faces in object space so a seam never crosses a stone.
	vec3 n = normalize(local_normal);
	vec3 w = n * n;
	w *= w;
	w /= dot(w, vec3(1.0));
	vec3 rock = texture(granite, coordinates.zy).rgb * w.x +
			texture(granite, coordinates.xz).rgb * w.y +
			texture(granite, coordinates.xy).rgb * w.z;
	vec2 x = texture(fissures, coordinates.zy).rg * 2.0 - 1.0;
	vec2 y = texture(fissures, coordinates.xz).rg * 2.0 - 1.0;
	vec2 z = texture(fissures, coordinates.xy).rg * 2.0 - 1.0;
	vec3 slope = vec3(0.0, -x.y, x.x) * w.x + vec3(y.x, 0.0, -y.y) * w.y +
			vec3(z.x, -z.y, 0.0) * w.z;
	NORMAL = normalize(mat3(VIEW_MATRIX) * normalize(n + slope * 0.79));
	float weathering = dot(rock, vec3(0.3, 0.56, 0.14));
	ALBEDO = COLOR.rgb * weathering * (weathering + 0.58);
	ROUGHNESS = 0.89;
	SPECULAR = 0.25;
}
