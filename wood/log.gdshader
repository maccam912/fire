shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D surface_state : repeat_enable, filter_linear;
uniform sampler2D bark : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D bark_depth : repeat_enable, filter_linear_mipmap;
uniform sampler2D bark_normal : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D carbon : repeat_enable, filter_linear_mipmap;
uniform sampler2D bed : repeat_disable, filter_linear;
uniform float profile[24];
uniform float broken_side;
uniform bool selected;
uniform vec2 offset;
uniform float aspect;
uniform float rings;
uniform float radius_m;
varying float settled;
varying vec2 dust_uv;

// A log wraps only along the angle. At either saw cut sample the last
// half-texel of wood so that the two ends never exchange heat visually.
vec2 state_uv(vec2 p) {
	return vec2(clamp(p.x, 0.5 / 24.0, 23.5 / 24.0), p.y);
}

vec2 grain_uv(vec2 p) {
	return vec2(p.y, p.x * aspect) + offset;
}

void vertex() {
	vec2 st = grain_uv(UV);
	float relief = textureLod(bark_depth, st, 3.0).r - 0.59;
	float gap = textureLod(carbon, st, 3.0).r;
	vec4 state = textureLod(surface_state, state_uv(UV), 0.0);
	float damage = 1.0 - state.g;
	float rim = smoothstep(0.82, 1.0, COLOR.g);
	float sample_x = clamp(UV.x * 24.0 - 0.5, 0.0, 23.0);
	int column = int(sample_x);
	float radius = mix(profile[column], profile[min(column + 1, 23)], fract(sample_x));
	VERTEX.yz *= radius * (1.0 + rim * (relief * 0.19 - damage * (gap * 0.16 + 0.014)));
	// COLOR.b marks the shared fracture rings and .a is the segment
	// midpoint. Each piece moves coherently to avoid stretching the bark.
	float scale = length(MODEL_MATRIX[1].xyz);
	settled = 0.0;
	dust_uv = st;
	if (scale < 0.36) {
		vec4 band = textureLod(carbon, vec2(COLOR.a * aspect, offset.x), 2.0);
		float split = 1.0 - smoothstep(0.332, 0.36, scale);
		float pinch = 1.0 - COLOR.b * split;
		settled = 1.0 - smoothstep(0.218 + 0.088 * band.g, 0.332, scale);
		float center = (COLOR.a - 0.5) * radius_m * TAU * aspect;
		float fleck = clamp(0.96 + relief * 1.1 - gap * 0.68, 0.48, 1.18);
		float size = clamp(0.43 + 0.70 * band.g - band.r, 0.18, 1.2);
		float width = size * mix(1.0, fleck, COLOR.g * pinch);
		float dx = (band.a - 0.5) * radius_m * 1.62;
		float dz = (band.b - 0.5) * radius_m * 3.05;
		// Keep the last crumbling charcoal on the growing ash bed.
		vec2 point = MODEL_MATRIX[3].xz + MODEL_MATRIX[0].xz * VERTEX.x;
		float ash = textureLod(bed, point / 1.2 + 0.5, 0.0).r;
		float floor_y = (0.16 * ash * ash + 0.001 - MODEL_MATRIX[3].y - VERTEX.x*MODEL_MATRIX[0].y) / MODEL_MATRIX[1].y;
		float h = floor_y + (radius_m * 0.94 + VERTEX.y) * mix(width, 1.0, COLOR.b) * pinch * 0.62;
		float theta = (band.g + 0.5 * band.b - 0.75) * 4.2;
		vec2 axis = vec2(cos(theta), sin(theta));
		vec2 xz = vec2((VERTEX.x - center) * (0.75 + 0.34 * size),
				VERTEX.z * width * pinch * 0.7);
		xz.x *= 1.0 - COLOR.b * 0.32;
		xz = mat2(axis, vec2(-axis.y, axis.x)) * xz + vec2(center + dx, dz);
		VERTEX.xz = mix(vec2(VERTEX.x, VERTEX.z * pinch), xz / vec2(1.0, scale), settled);
		VERTEX.y = mix(VERTEX.y, h, split);
		NORMAL = normalize(mix(NORMAL, vec3(0.11, 1.0, 0.0), settled * 0.80));
		dust_uv = xz * 5.3 + offset;
	}
}

void fragment() {
	bool end = COLOR.r > 0.5;
	vec2 st = grain_uv(UV);
	vec2 section = UV2 + (offset - 0.5) * 0.28;
	if (end) {
		st = section / TAU + offset;
	}
	vec4 plates = texture(carbon, st);
	float depth = texture(bark_depth, st).r;
	if (settled > 0.0) {
		plates = mix(plates, texture(carbon, dust_uv), settled);
		depth = mix(depth, texture(bark_depth, dust_uv).r, settled);
	}
	vec2 bark_n = texture(bark_normal, st).rg * 2.0 - 1.0;
	vec3 fresh = texture(bark, st).rgb;
	float split = plates.r;
	float grain = plates.g;
	vec2 unburned_n = bark_n;
	vec4 fuel = texture(surface_state, state_uv(UV));
	if (end) {
		// Interpolate the center from all four quadrants. The cap is
		// not a separate simulated surface and must join the rim.
		float edge = COLOR.g;
		float u = state_uv(UV).x;
		vec4 center = 0.25 * (
			texture(surface_state, vec2(u, 0.125)) + texture(surface_state, vec2(u, 0.375)) +
			texture(surface_state, vec2(u, 0.625)) + texture(surface_state, vec2(u, 0.875)));
		fuel = mix(center, fuel, smoothstep(0.15, 1.0, edge));
		float radius = length(section);
		float phase = radius * rings + depth * 0.48 + grain * 0.28 + sin(radius * 21.0) * 0.37;
		float latewood = smoothstep(0.18, 1.0, sin(phase * TAU));
		float heart = smoothstep(0.42, 0.67, radius + 0.065 * depth);
		float crust = smoothstep(0.86, 0.95, edge + (0.57 - depth) * 0.18);
		// Seasoning checks propagate along the radius from the pith.
		float angle = atan(section.y, section.x) + offset.x * 5.0;
		float slit = abs(sin(angle * 1.5 + 0.41 * sin(angle) + 0.08 * sin(radius * 11.0) + 0.24 * grain));
		float checks = (1.0 - smoothstep(0.012, 0.068, slit * radius)) *
				(1.0 - smoothstep(0.10, 0.86, radius + 0.42 * sin(angle)));
		vec3 cut = mix(vec3(0.32, 0.145, 0.058), vec3(0.56, 0.34, 0.16), heart);
		cut *= (0.56 + 0.5 * grain + 0.28 * depth - 0.34 * latewood) * (1.0 - 0.94 * checks);
		fresh = mix(cut, fresh, crust);
		if (broken_side * (UV.x - 0.5) < 0.0) {
			fresh *= 0.54 + 0.49 * grain;
			split = max(split, 0.8 * checks);
		}
		unburned_n = bark_n * (0.20 + 0.75 * crust) + section * latewood * 0.08;
		split = max(split, checks);
	}

	float luminance = dot(fresh, vec3(0.33, 0.52, 0.15));
	float variation = (grain - 0.5) + (depth - 0.58) * 0.42;
	float carbonized = smoothstep(0.035, 0.38, 1.0 - fuel.g + fuel.b * 0.35 - variation * 0.19);
	float residue = smoothstep(0.24, 0.99, fuel.a - variation * 0.49);
	// Carbonized flakes are dark and glossier than dry wood. Powdery
	// mineral ash first collects on the exposed tops of those flakes.
	vec3 black = vec3(0.024, 0.022, 0.021) * (0.2 + grain + luminance * 2.3);
	vec3 ash = vec3(0.33, 0.31, 0.29) * (0.35 + grain + depth * 0.34);
	ash *= mix(1.0, clamp(0.1 + 1.3 * grain, 0.14, 1.05), settled);
	vec3 coal = mix(black, ash, residue) * (1.0 - split * 0.94);
	fresh *= 0.50 + 0.74 * depth;
	ALBEDO = mix(fresh, coal, carbonized);
	ROUGHNESS = mix(0.87, mix(0.62, 0.97, residue), carbonized);
	SPECULAR = 0.25;
	vec2 coal_n = (plates.ba * 2.0 - 1.0) * 0.87 + bark_n * 0.33;
	NORMAL_MAP = vec3(0.5 + 0.5 * mix(unburned_n, coal_n, carbonized), 1.0);

	// The large-scale heat distribution comes only from the solid solver.
	// Char insulates its face. Fissures expose hotter material underneath.
	float heat = clamp((fuel.r - 0.36) / 0.54, 0.0, 1.2);
	float hot = heat * heat;
	float exposure = pow(split, 1.85) + 0.002 + 0.082 * smoothstep(0.53, 0.92, grain);
	float intensity = 10.8 * hot * heat * exposure * (0.14 + 1.6 * smoothstep(0.24, 0.81, grain + (0.55 - depth) * 0.57));
	intensity *= smoothstep(0.0, 0.14, fuel.b + 0.25 * (1.0 - fuel.g));
	intensity *= 1.0 - smoothstep(0.48, 1.0, fuel.a);
	EMISSION = vec3(1.0, 0.011 + 0.17 * hot * split, 0.012 * hot * split) * intensity;
	if (selected) {
		float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.4);
		float ends = smoothstep(0.478, 0.492, abs(UV.x - 0.5)) * smoothstep(0.86, 0.97, COLOR.g);
		EMISSION += vec3(1.0, 0.45, 0.085) * (0.04 + 1.65 * rim + 0.56 * ends);
	}
}
