shader_type spatial;
render_mode unshaded, cull_disabled;

uniform sampler2D forest : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 mist : source_color = vec3(0.104, 0.196, 0.276);

void fragment() {
	float light = texture(forest, UV).g;
	ALBEDO = mix(vec3(0.0007, 0.0018, 0.003), mist, light);
}
