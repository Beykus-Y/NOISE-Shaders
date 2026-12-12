
#include "/lib/noise_common.glsl"
#include "/lib/noise_options.glsl"
#include "/lib/noise_render_scale.glsl"

#if BLOOM == 1 && BLOOM_RESOLUTION == 0
const vec2 workGroupsRender = vec2(0.5, 0.5);
#else
const ivec3 workGroups = ivec3(1, 1, 1);
#endif
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

uniform sampler2D colortex0;
uniform float viewWidth;
uniform float viewHeight;
uniform vec3 sunPosition;
uniform mat4 gbufferModelView;
uniform int isEyeInWater;

layout(rgba16f) writeonly uniform image2D noise_bloom_img;

vec2 noiseBloomSourceUv(vec2 logicalUv, vec2 fullSize) {
	vec2 scale = noiseRenderScale2(fullSize);
	vec2 halfPixel = 0.5 / fullSize;
	return clamp(logicalUv * scale, halfPixel, scale - halfPixel);
}

vec3 noiseBloomSample(vec2 logicalUv, vec2 fullSize) {
	return texture(colortex0, noiseBloomSourceUv(logicalUv, fullSize)).rgb;
}

void main() {
	#if BLOOM == 0 || BLOOM_RESOLUTION != 0
	return;
	#else
	ivec2 bloomPixel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 bloomSize = noiseHalfScene(ivec2(viewWidth, viewHeight), imageSize(noise_bloom_img));
	if (any(greaterThanEqual(bloomPixel, bloomSize))) return;

	vec2 fullSize = vec2(viewWidth, viewHeight);
	vec2 logicalUv = (vec2(bloomPixel) + 0.5) / vec2(bloomSize);
	vec2 pixel = 1.0 / fullSize;
	float resScale = max(viewHeight / 1080.0, 1.0);
	vec2 innerStep = pixel * (1.25 * resScale);
	vec3 blur = noiseBloomSample(logicalUv, fullSize) * 0.28;
	blur += noiseBloomSample(logicalUv + vec2( innerStep.x,  innerStep.y), fullSize) * 0.18;
	blur += noiseBloomSample(logicalUv + vec2(-innerStep.x,  innerStep.y), fullSize) * 0.18;
	blur += noiseBloomSample(logicalUv + vec2( innerStep.x, -innerStep.y), fullSize) * 0.18;
	blur += noiseBloomSample(logicalUv + vec2(-innerStep.x, -innerStep.y), fullSize) * 0.18;

	float nightFactor = noiseNight(noiseDaylight(sunPosition, gbufferModelView));
	float bloomMask = smoothstep(0.90, 1.80, dot(blur, NOISE_LUMA));
	float bloomMedium = isEyeInWater == 0 ? 1.0 : (isEyeInWater == 1 ? 0.24 : 0.34);
	vec3 contribution = blur * bloomMask * mix(0.055, 0.10, nightFactor);
	if (nightFactor > 0.0) {
		vec2 midStep = pixel * (4.25 * resScale);
		vec2 outerStep = pixel * (7.50 * resScale);
		vec3 wideBlur = vec3(0.0);
		wideBlur += noiseBloomSample(logicalUv + vec2( midStep.x, 0.0), fullSize);
		wideBlur += noiseBloomSample(logicalUv + vec2(-midStep.x, 0.0), fullSize);
		wideBlur += noiseBloomSample(logicalUv + vec2(0.0,  midStep.y), fullSize);
		wideBlur += noiseBloomSample(logicalUv + vec2(0.0, -midStep.y), fullSize);
		wideBlur += noiseBloomSample(logicalUv + vec2( outerStep.x,  outerStep.y), fullSize);
		wideBlur += noiseBloomSample(logicalUv + vec2(-outerStep.x,  outerStep.y), fullSize);
		wideBlur += noiseBloomSample(logicalUv + vec2( outerStep.x, -outerStep.y), fullSize);
		wideBlur += noiseBloomSample(logicalUv + vec2(-outerStep.x, -outerStep.y), fullSize);
		wideBlur *= 0.125;

		float nightBloomMask = smoothstep(0.72, 1.55, dot(wideBlur, NOISE_LUMA));
		contribution += wideBlur * nightBloomMask * nightFactor * 0.105;
	}
	imageStore(noise_bloom_img, bloomPixel,
		vec4(contribution * bloomMedium, 1.0));
	#endif
}
