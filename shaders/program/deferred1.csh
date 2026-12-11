#include "/lib/noise_common.glsl"
#include "/lib/noise_options.glsl"
#include "/lib/noise_render_scale.glsl"
#include "/lib/noise_ssgi.glsl"

#if SSGI > 0
const vec2 workGroupsRender = vec2(0.5, 0.5);
#else
const ivec3 workGroups = ivec3(1, 1, 1);
#endif
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

uniform sampler2D noise_ssgi_sampler;
uniform sampler2D colortex1;
uniform sampler2D depthtex1;
uniform mat4 gbufferProjectionInverse;
uniform float viewWidth;
uniform float viewHeight;

layout(rgba16f) writeonly uniform image2D noise_ssgi_history_img;
layout(r32f) writeonly uniform image2D noise_ssgi_depth_img;

void main() {
	#if SSGI == 0
	return;
	#else
	ivec2 ssgiPixel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 ssgiSize = imageSize(noise_ssgi_history_img);
	if (any(greaterThanEqual(ssgiPixel, ssgiSize))) return;

	vec2 fullSize = vec2(viewWidth, viewHeight);
	vec2 renderScale = noiseRenderScale2(fullSize);
	vec2 fullPixelSize = 1.0 / fullSize;
	vec2 minUv = fullPixelSize * 0.5;
	vec2 maxUv = renderScale - fullPixelSize * 0.5;

	vec2 logicalUv = (vec2(ssgiPixel) + 0.5) / vec2(ssgiSize);
	vec2 physicalUv = clamp(logicalUv * renderScale, minUv, maxUv);

	float centerDepth = textureLod(depthtex1, physicalUv, 0.0).r;
	imageStore(noise_ssgi_depth_img, ssgiPixel, vec4(centerDepth, 0.0, 0.0, 1.0));

	if (centerDepth >= 0.9999) {
		imageStore(noise_ssgi_history_img, ssgiPixel, vec4(0.0));
		return;
	}

	vec4 centerNormSample = textureLod(colortex1, physicalUv, 0.0);
	if (centerNormSample.a < 0.5) {
		imageStore(noise_ssgi_history_img, ssgiPixel, vec4(0.0));
		return;
	}
	vec3 centerNormal = noiseSafeNormalize(centerNormSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0));
	float centerLinearZ = noiseSsgiLinearDepth(gbufferProjectionInverse, centerDepth);

	vec4 centerSample = texelFetch(noise_ssgi_sampler, ssgiPixel, 0);
	vec3 filteredGi = centerSample.rgb;
	float totalWeight = 1.0;

	const ivec2 offsets[8] = ivec2[8](
		ivec2(-1, 0), ivec2(1, 0), ivec2(0, -1), ivec2(0, 1),
		ivec2(-1, -1), ivec2(1, -1), ivec2(-1, 1), ivec2(1, 1)
	);
	const float kernelWeights[8] = float[8](
		0.75, 0.75, 0.75, 0.75,
		0.50, 0.50, 0.50, 0.50
	);

	for (int i = 0; i < 8; ++i) {
		ivec2 tapPixel = clamp(ssgiPixel + offsets[i], ivec2(0), ssgiSize - 1);
		vec2 tapLogicalUv = (vec2(tapPixel) + 0.5) / vec2(ssgiSize);
		vec2 tapPhysicalUv = clamp(tapLogicalUv * renderScale, minUv, maxUv);

		float tapDepth = textureLod(depthtex1, tapPhysicalUv, 0.0).r;
		if (tapDepth >= 0.9999) continue;

		vec4 tapNormSample = textureLod(colortex1, tapPhysicalUv, 0.0);
		if (tapNormSample.a < 0.5) continue;

		vec3 tapNormal = noiseSafeNormalize(tapNormSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0));
		float normalWeight = pow(max(dot(centerNormal, tapNormal), 0.0), 8.0);
		float tapLinearZ = noiseSsgiLinearDepth(gbufferProjectionInverse, tapDepth);
		float depthDiff = abs(centerLinearZ - tapLinearZ) / max(centerLinearZ * 0.06, 0.08);
		float depthWeight = exp(-depthDiff * depthDiff);
		float w = kernelWeights[i] * normalWeight * depthWeight;

		filteredGi += texelFetch(noise_ssgi_sampler, tapPixel, 0).rgb * w;
		totalWeight += w;
	}

	imageStore(noise_ssgi_history_img, ssgiPixel,
		vec4(filteredGi / max(totalWeight, 1e-4), centerSample.a));
	#endif
}