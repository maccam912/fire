shader_type spatial;
render_mode cull_disabled, specular_disabled;

uniform sampler2D frond : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D mask : filter_linear_mipmap, repeat_disable;

void fragment() {
	ALBEDO = texture(frond, UV).rgb * COLOR.rgb * 1.36 + vec3(0.011, 0.017, 0.006);
	ALPHA = texture(mask, UV).r;
	ALPHA_SCISSOR_THRESHOLD = 0.37;
	NORMAL = normalize(NORMAL + mat3(VIEW_MATRIX) * vec3(0.0, 1.23, 0.0));
	ROUGHNESS = 1.0;
}
