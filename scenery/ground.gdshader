shader_type spatial;
render_mode specular_disabled;

uniform sampler2D litter : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D litter_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D forest : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D forest_normal : hint_normal, filter_linear_mipmap, repeat_enable;

void fragment() {
	vec2 ash_uv = UV * 0.86;
	vec2 moss_uv = UV * 0.39;
	vec3 ash = texture(litter, ash_uv).rgb;
	vec3 moss = texture(forest, moss_uv).rgb;
	float radius = length(UV) + clamp(ash.r - moss.g, -0.12, 0.068);
	float edge = smoothstep(0.84, 1.63, radius);
	// A ring of contact occlusion below the stones, plus a bed of cold spent ash.
	float contact = smoothstep(0.06, 0.21, abs(length(UV) - 0.64));
	float pit = 1.0 - smoothstep(0.47, 0.73, radius);
	vec3 coal = vec3(dot(ash, vec3(0.30, 0.58, 0.12))) * 0.22;
	ALBEDO = mix(mix(ash, coal, pit), moss * 0.59, edge) * mix(0.24, 1.0, contact) * COLOR.rgb;
	NORMAL_MAP = mix(texture(litter_normal, ash_uv).rgb, texture(forest_normal, moss_uv).rgb, edge);
	NORMAL_MAP_DEPTH = mix(1.6, 0.85, edge);
	ROUGHNESS = 1.0;
}
