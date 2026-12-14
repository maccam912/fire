shader_type spatial;
render_mode specular_disabled;

// Match the footprint and square-root depth encoding of native/src/ash.rs.
uniform sampler2D bed : repeat_disable, filter_linear;
uniform sampler2D carbon : repeat_enable, filter_linear_mipmap;
uniform sampler2D litter : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D litter_normal : filter_linear_mipmap, repeat_enable;
uniform bool chip;
varying vec2 grain;
varying float glow;
varying float shade;
varying float thickness;

float depth_at(vec2 p) {
	float r = textureLod(bed, p, 0.0).r;
	return 0.16 * r * r;
}

void vertex() {
	vec2 point = chip ? MODEL_MATRIX[3].xz : VERTEX.xz;
	vec2 p = point / 1.2 + 0.5;
	float h = depth_at(p);
	thickness = h;
	glow = textureLod(bed, p, 0.0).g;
	// Tuck undeposited regions beneath the rough terrain outside the ring.
	float floor_y = h - (0.0007 + 0.04 * smoothstep(0.5, 0.81, length(point))) *
			(1.0 - smoothstep(0.0, 0.0005, h));
	if (chip) {
		grain = UV * 0.15 + INSTANCE_CUSTOM.xy;
		// A few crumbs scatter several centimetres beyond the powder.
		float nearby = depth_at(p + (INSTANCE_CUSTOM.xy - 0.5) * 0.115);
		float growth = smoothstep(0.0, 0.001 + 0.008 * INSTANCE_CUSTOM.z, max(h, 0.42 * nearby));
		vec2 fleck = textureLod(carbon, grain, 2.0).rg;
		VERTEX *= growth * (0.68 + 0.78 * fleck.g - 0.48 * fleck.r);
		VERTEX.y += floor_y / MODEL_MATRIX[1].y;
		shade = 0.09 + 1.15 * INSTANCE_CUSTOM.w;
		glow *= 0.36 + 1.19 * INSTANCE_CUSTOM.x;
	} else {
		grain = point * 4.8;
		float relief = textureLod(carbon, grain, 2.0).g - 0.5;
		vec2 offset = vec2(1.0 / 96.0, 0.0);
		float dx = depth_at(p + offset.xy) - depth_at(p - offset.xy);
		float dz = depth_at(p + offset.yx) - depth_at(p - offset.yx);
		NORMAL = normalize(vec3(-dx, 2.0 * 1.2 / 96.0, -dz));
		VERTEX.y = floor_y + min(0.008, h * 0.9) * relief;
		shade = 0.59 + relief * 0.54;
	}
}

void fragment() {
	vec4 dust = texture(carbon, mat2(vec2(1.7, 2.5), vec2(-2.5, 1.7)) * grain);
	vec4 crust = texture(carbon, grain + (dust.ba - 0.5) * 0.12);
	float fissure = max(crust.r, dust.r * 0.77);
	float flakes = crust.g * 0.66 + dust.g * 0.68;
	float hot = smoothstep(0.04, 0.93, glow);
	vec3 powder = mix(vec3(0.07, 0.065, 0.06), vec3(0.64, 0.62, 0.58),
			smoothstep(0.36, 1.05, flakes)) * shade;
	vec3 albedo = mix(powder, vec3(0.019), hot * 0.95) * (1.0 - 0.92 * fissure);
	vec3 detail = vec3(mix(crust.ba, dust.ba, 0.55), 1.0);
	float cover = 1.0;
	if (!chip) {
		// In a thin dusting, let the original soil show through between
		// flakes. Match the pit colour and normals in ground.gdshader.
		vec2 soil_uv = grain * (0.86 / 4.8);
		vec3 soil = texture(litter, soil_uv).rgb;
		vec3 soot = vec3(dot(soil, vec3(0.30, 0.58, 0.12))) * 0.22;
		float clumps = clamp(2.1 * flakes - 0.65 * fissure - 0.38, 0.16, 2.0);
		cover = smoothstep(0.0007, 0.013, thickness * clumps);
		albedo = mix(soot, albedo, cover);
		detail = mix(texture(litter_normal, soil_uv).rgb, detail, cover);
	}
	ALBEDO = albedo;
	NORMAL_MAP = detail;
	NORMAL_MAP_DEPTH = 1.6 - 0.6 * cover;
	ROUGHNESS = 0.96;
	float live = (0.035 + 0.72 * fissure + 0.18 * smoothstep(0.76, 1.0, flakes)) * hot * hot;
	EMISSION = vec3(1.0, 0.012 + 0.1 * hot, 0.002) * live * (chip ? 7.0 : 3.5 * cover);
}
