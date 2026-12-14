shader_type spatial;
render_mode unshaded, cull_front, depth_draw_never, depth_test_disabled, fog_disabled, blend_premul_alpha;

uniform sampler2D grid : filter_linear, repeat_disable;
uniform sampler2D previous_grid : filter_linear, repeat_disable;
uniform float grid_blend = 1.0;
uniform sampler3D turbulence : filter_linear, repeat_enable;
uniform sampler2D scene_depth : hint_depth_texture, repeat_disable, filter_nearest;
uniform float seconds;
uniform float drift;
uniform float intensity = 1.0;
uniform float step_m = 0.011;
varying vec3 world;

const vec3 LOW = vec3(-0.875,-0.03125,-0.75);
const vec3 HIGH = vec3(0.875,1.71875,0.75);

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// The CPU lays out the 56x56 planes in 8 columns x 6 rows.
vec4 field(vec3 p) {
	vec3 at = clamp((p - LOW)*32.0, vec3(0.5), vec3(55.5,55.5,47.49));
	float z = floor(at.z-0.5);
	vec2 st = at.xy/56.0;
	vec2 uv0 = vec2(mod(z,8.0),floor(z*0.125));
	vec2 uv1 = vec2(mod(z+1.0,8.0),floor((z+1.0)*0.125));
	uv0 = (uv0+st)/vec2(8.0,6.0);
	uv1 = (uv1+st)/vec2(8.0,6.0);
	float slice = at.z-0.5-z;
	vec4 current = mix(textureLod(grid,uv0,0.0),textureLod(grid,uv1,0.0),slice);
	if (grid_blend < 1.0) {
		vec4 previous = mix(textureLod(previous_grid,uv0,0.0),textureLod(previous_grid,uv1,0.0),slice);
		return mix(previous,current,grid_blend);
	}
	return current;
}

// Integrate a narrow emitting layer along a ray segment. A tangent ray
// spends longer inside it than one through the center of the flame.
float layer(float a, float b, float center, float width) {
	float low=min(a,b);
	float high=max(a,b);
	float half_gap=max((high-low)*0.5,0.001);
	float mid=(low+high)*0.5-center;
	return width*(smoothstep(-width,width,mid+half_gap)-smoothstep(-width,width,mid-half_gap))/(2.0*half_gap);
}

void fragment() {
	vec3 origin = CAMERA_POSITION_WORLD;
	vec3 dir = normalize(world-origin);
	vec3 end0=(LOW-origin)/dir;
	vec3 end1=(HIGH-origin)/dir;
	vec3 near_hit=min(end0,end1);
	vec3 far_hit=max(end0,end1);
	float start = max(0.0,max(near_hit.x,max(near_hit.y,near_hit.z)));
	float end = min(far_hit.x,min(far_hit.y,far_hit.z));
	float depth=textureLod(scene_depth,SCREEN_UV,0.0).r;
	vec4 hit=INV_PROJECTION_MATRIX*vec4(SCREEN_UV*2.0-1.0,depth,1.0);
	end=min(end,length(hit.xyz)/max(hit.w,0.00001));
	float dither=fract(52.982*fract(dot(FRAGCOORD.xy,vec2(0.06711056,0.00583715))));
	float t=start+mix(0.40,0.60,dither)*step_m;
	float last=0.0;
	vec3 light=vec3(0.0);
	float transmittance=1.0;
	vec3 advect=vec3(drift*0.4,seconds*0.93,0.0);
	for(int k=0;k<155;k++) {
		if(t>=end || transmittance<0.012) break;
		vec3 p=origin+t*dir;
		vec4 raw=field(p);
		if(raw.r+raw.b<0.012) {
			last=0.0;
			t+=0.039;
			continue;
		}
		// Only introduce unresolved eddies as the gases clear the wood.
		float lift=smoothstep(0.19,1.0,raw.a);
		vec3 coord=(p-advect)*vec3(1.1,0.50,1.1);
		vec4 eddy=textureLod(turbulence,coord,0.0)-0.5;
		vec4 fine=textureLod(turbulence,coord*2.15+eddy.rgb*0.16+seconds*0.16,0.0)-0.5;
		vec4 g=field(p+(eddy.xyz+0.23*fine.zxy)*lift*0.152);
		float ripple=eddy.w+fine.w*0.32;
		float activity=g.g*1.11;
		float mixture=g.r*1.645;
		float sheet=mixture*0.59+activity*0.53+ripple*(0.076+0.48*lift);
		float edge=smoothstep(0.0,0.16,min(min(0.875-abs(p.x),0.75-abs(p.z)),1.719-p.y));
		float mask=smoothstep(0.08,0.23,raw.a)*edge;
		float reactive=smoothstep(0.018,0.17,activity)*mask*smoothstep(0.025,0.09,p.y);
		float front=layer(last,sheet,0.50,0.038);
		float lean=layer(last,sheet,0.383,0.052);
		float inner=layer(last,sheet,0.59,0.15);
		float clear=(1.0-lift)*smoothstep(0.16,0.32,raw.a);
		// Soot incandescence and a faint chemiluminescent zone on the
		// air side. This is a two-band approximation, not spectroscopy.
		float soot=reactive*(1.0-0.76*clear)*(front*40.0+inner*2.2);
		float blue=reactive*lean*(0.32+5.8*clear)*(1.0-smoothstep(0.12,0.48,g.b));
		vec3 radiance=soot*vec3(1.0,0.085+front*0.24+0.04*inner,0.006+0.011*front)
				+blue*vec3(0.041,0.26,1.0);
		float density=g.b*mask*max(0.05,1.0+ripple*lift*3.4)*(1.0-0.85*smoothstep(0.09,0.45,activity));
		vec3 scatter=vec3(0.064,0.078,0.103)+vec3(0.24,0.115,0.055)*intensity*exp(-p.y*3.8);
		float ds=min(step_m,end-t);
		// Hot soot also absorbs light from the back of the flame. This
		// keeps overlapping flame sheets from washing out the whole pile.
		float atten=exp(-ds*(density*7.2+soot*0.29));
		light+=transmittance*ds*(density*7.2*scatter+radiance);
		last=sheet;
		transmittance*=atten;
		t+=step_m;
	}
	ALBEDO=light;
	ALPHA=1.0-transmittance;
}
