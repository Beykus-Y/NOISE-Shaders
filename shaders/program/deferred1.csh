#include "/lib/noise_common.glsl"
#include "/lib/noise_options.glsl"
#include "/lib/noise_render_scale.glsl"
#include "/lib/noise_ssgi.glsl"

#if SSGI > 0 || VOLUMETRICS >= 2 || AO == 2
const vec2 workGroupsRender = vec2(0.5, 0.5);
#else
const ivec3 workGroups = ivec3(1, 1, 1);
#endif
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

uniform sampler2D noise_ssgi_sampler;
uniform sampler2D noise_vol_sampler;
uniform sampler2D noise_ao_sampler;
uniform sampler2D colortex1;
uniform sampler2D depthtex1;
uniform mat4 gbufferProjectionInverse;
uniform float viewWidth;
uniform float viewHeight;

layout(rgba16f) writeonly uniform image2D noise_ssgi_history_img;
layout(rgba16f) writeonly uniform image2D noise_vol_history_img;
layout(rg16f) writeonly uniform image2D noise_ao_history_img;
layout(r32f) writeonly uniform image2D noise_ssgi_depth_img;

void main() {
	#if SSGI == 0 && VOLUMETRICS < 2 && AO != 2
	return;
	#else
	ivec2 halfPixel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 halfSize = imageSize(noise_ssgi_depth_img);
	if (any(greaterThanEqual(halfPixel, halfSize))) return;

	vec2 fullSize = vec2(viewWidth, viewHeight);
	vec2 renderScale = noiseRenderScale2(fullSize);
	vec2 fullPixelSize = 1.0 / fullSize;
	vec2 minUv = fullPixelSize * 0.5;
	vec2 maxUv = renderScale - fullPixelSize * 0.5;

	vec2 logicalUv = (vec2(halfPixel) + 0.5) / vec2(halfSize);
	vec2 physicalUv = clamp(logicalUv * renderScale, minUv, maxUv);

	float centerDepth = textureLod(depthtex1, physicalUv, 0.0).r;
	imageStore(noise_ssgi_depth_img, halfPixel, vec4(centerDepth, 0.0, 0.0, 1.0));
	bool centerSky = centerDepth >= 0.9999;
	float centerLinearZ = centerSky ? 1000.0 : noiseSsgiLinearDepth(gbufferProjectionInverse, centerDepth);

	const ivec2 offsets[8] = ivec2[8](
		ivec2(-1, 0), ivec2(1, 0), ivec2(0, -1), ivec2(0, 1),
		ivec2(-1, -1), ivec2(1, -1), ivec2(-1, 1), ivec2(1, 1)
	);
	const float kernelWeights[8] = float[8](
		0.75, 0.75, 0.75, 0.75,
		0.50, 0.50, 0.50, 0.50
	);

	#if SSGI > 0
	if (centerSky) {
		imageStore(noise_ssgi_history_img, halfPixel, vec4(0.0));
	} else {
		vec4 centerNormSample = textureLod(colortex1, physicalUv, 0.0);
		if (centerNormSample.a < 0.5) {
			imageStore(noise_ssgi_history_img, halfPixel, vec4(0.0));
		} else {
			vec3 centerNormal = noiseSafeNormalize(centerNormSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0));
			vec4 centerSample = texelFetch(noise_ssgi_sampler, halfPixel, 0);
			vec3 filteredGi = centerSample.rgb;
			float totalWeight = 1.0;

			for (int i = 0; i < 8; ++i) {
				ivec2 tapPixel = clamp(halfPixel + offsets[i], ivec2(0), halfSize - 1);
				vec2 tapLogicalUv = (vec2(tapPixel) + 0.5) / vec2(halfSize);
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
			imageStore(noise_ssgi_history_img, halfPixel,
				vec4(filteredGi / max(totalWeight, 1e-4), centerSample.a));
		}
	}
	#endif

	#if VOLUMETRICS >= 2
	vec4 centerVol = texelFetch(noise_vol_sampler, halfPixel, 0);
	vec4 filteredVol = centerVol;
	float volWeightSum = 1.0;
	for (int i = 0; i < 8; ++i) {
		ivec2 tapPixel = clamp(halfPixel + offsets[i], ivec2(0), halfSize - 1);
		vec2 tapLogicalUv = (vec2(tapPixel) + 0.5) / vec2(halfSize);
		vec2 tapPhysicalUv = clamp(tapLogicalUv * renderScale, minUv, maxUv);
		float tapDepth = textureLod(depthtex1, tapPhysicalUv, 0.0).r;
		bool tapSky = tapDepth >= 0.9999;
		if (tapSky != centerSky) continue;
		float tapLinearZ = tapSky ? 1000.0 : noiseSsgiLinearDepth(gbufferProjectionInverse, tapDepth);
		float depthDiff = centerSky ? 0.0 : abs(centerLinearZ - tapLinearZ) / max(centerLinearZ * 0.10, 0.25);
		float w = kernelWeights[i] * exp(-depthDiff * depthDiff);
		filteredVol += texelFetch(noise_vol_sampler, tapPixel, 0) * w;
		volWeightSum += w;
	}
	imageStore(noise_vol_history_img, halfPixel, filteredVol / max(volWeightSum, 1e-4));
	#endif

	#if AO == 2
	if (centerSky) {
		imageStore(noise_ao_history_img, halfPixel, vec4(1.0, 0.0, 0.0, 1.0));
	} else {
		vec4 aoNormSample = textureLod(colortex1, physicalUv, 0.0);
		if (aoNormSample.a < 0.5) {
			imageStore(noise_ao_history_img, halfPixel, vec4(1.0, 0.0, 0.0, 1.0));
		} else {
			vec3 aoCenterN = noiseSafeNormalize(aoNormSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0));
			vec2 centerAo = texelFetch(noise_ao_sampler, halfPixel, 0).rg;
			float aoAccum = centerAo.r;
			float aoW = 1.0;
			for (int i = 0; i < 8; ++i) {
				ivec2 tapPixel = clamp(halfPixel + offsets[i], ivec2(0), halfSize - 1);
				vec2 tapLogUv = (vec2(tapPixel) + 0.5) / vec2(halfSize);
				vec2 tapPhysUv = clamp(tapLogUv * renderScale, minUv, maxUv);
				float tapD = textureLod(depthtex1, tapPhysUv, 0.0).r;
				if (tapD >= 0.9999) continue;
				vec4 tapN = textureLod(colortex1, tapPhysUv, 0.0);
				if (tapN.a < 0.5) continue;
				vec3 tapNormal = noiseSafeNormalize(tapN.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0));
				float nW = pow(max(dot(aoCenterN, tapNormal), 0.0), 8.0);
				float tapZ = noiseSsgiLinearDepth(gbufferProjectionInverse, tapD);
				float dDiff = abs(centerLinearZ - tapZ) / max(centerLinearZ * 0.06, 0.08);
				float w = kernelWeights[i] * nW * exp(-dDiff * dDiff);
				aoAccum += texelFetch(noise_ao_sampler, tapPixel, 0).r * w;
				aoW += w;
			}
			imageStore(noise_ao_history_img, halfPixel, vec4(aoAccum / max(aoW, 1e-4), centerAo.g, 0.0, 1.0));
		}
	}
	#endif
	#endif
}