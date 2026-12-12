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
layout(rg8) writeonly uniform image2D noise_ao_history_img;
layout(r32f) writeonly uniform image2D noise_ssgi_depth_img;

void main() {
	#if SSGI == 0 && VOLUMETRICS < 2 && AO != 2
	return;
	#else
	ivec2 halfPixel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 halfSize = noiseHalfScene(ivec2(viewWidth, viewHeight), imageSize(noise_ssgi_depth_img));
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

	vec4 centerNormSample = (!centerSky && (SSGI > 0 || AO == 2))
		? textureLod(colortex1, physicalUv, 0.0)
		: vec4(0.0);
	bool hasCenterNormal = !centerSky && centerNormSample.a >= 0.5;
	vec3 centerNormal = hasCenterNormal
		? noiseSafeNormalize(centerNormSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0))
		: vec3(0.0, 1.0, 0.0);

	#if SSGI > 0
	vec4 centerGi = hasCenterNormal ? texelFetch(noise_ssgi_sampler, halfPixel, 0) : vec4(0.0);
	vec3 filteredGi = centerGi.rgb;
	float giWeightSum = 1.0;
	#endif

	#if VOLUMETRICS >= 2
	vec4 centerVol = texelFetch(noise_vol_sampler, halfPixel, 0);
	vec4 filteredVol = centerVol;
	float volWeightSum = 1.0;
	#endif

	#if AO == 2
	vec2 centerAo = hasCenterNormal ? texelFetch(noise_ao_sampler, halfPixel, 0).rg : vec2(1.0, 0.0);
	float aoAccum = centerAo.r;
	float aoWeightSum = 1.0;
	#endif

	const ivec2 offsets[8] = ivec2[8](
		ivec2(-1, 0), ivec2(1, 0), ivec2(0, -1), ivec2(0, 1),
		ivec2(-1, -1), ivec2(1, -1), ivec2(-1, 1), ivec2(1, 1)
	);
	const float kernelWeights[8] = float[8](
		0.75, 0.75, 0.75, 0.75,
		0.50, 0.50, 0.50, 0.50
	);

	// Unified 8-tap bilateral spatial filter: reads depth & normal once per neighbor
	// and shares weights across SSGI, Volumetrics 2.0, and GTAO.
	for (int i = 0; i < 8; ++i) {
		ivec2 tapPixel = clamp(halfPixel + offsets[i], ivec2(0), halfSize - 1);
		vec2 tapLogicalUv = (vec2(tapPixel) + 0.5) / vec2(halfSize);
		vec2 tapPhysicalUv = clamp(tapLogicalUv * renderScale, minUv, maxUv);

		float tapDepth = textureLod(depthtex1, tapPhysicalUv, 0.0).r;
		bool tapSky = tapDepth >= 0.9999;
		float tapLinearZ = tapSky ? 1000.0 : noiseSsgiLinearDepth(gbufferProjectionInverse, tapDepth);
		float kw = kernelWeights[i];

		#if VOLUMETRICS >= 2
		if (tapSky == centerSky) {
			float volDiff = centerSky ? 0.0 : abs(centerLinearZ - tapLinearZ) / max(centerLinearZ * 0.10, 0.25);
			float vw = kw * exp(-volDiff * volDiff);
			filteredVol += texelFetch(noise_vol_sampler, tapPixel, 0) * vw;
			volWeightSum += vw;
		}
		#endif

		#if SSGI > 0 || AO == 2
		if (hasCenterNormal && !tapSky) {
			vec4 tapNormSample = textureLod(colortex1, tapPhysicalUv, 0.0);
			if (tapNormSample.a >= 0.5) {
				vec3 tapNormal = noiseSafeNormalize(tapNormSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0));
				float normalWeight = max(dot(centerNormal, tapNormal), 0.0);
				normalWeight *= normalWeight;
				normalWeight *= normalWeight;
				normalWeight *= normalWeight;
				float depthDiff = abs(centerLinearZ - tapLinearZ) / max(centerLinearZ * 0.06, 0.08);
				float w = kw * normalWeight * exp(-depthDiff * depthDiff);
				#if SSGI > 0
				filteredGi += texelFetch(noise_ssgi_sampler, tapPixel, 0).rgb * w;
				giWeightSum += w;
				#endif
				#if AO == 2
				aoAccum += texelFetch(noise_ao_sampler, tapPixel, 0).r * w;
				aoWeightSum += w;
				#endif
			}
		}
		#endif
	}

	#if SSGI > 0
	imageStore(noise_ssgi_history_img, halfPixel,
		hasCenterNormal ? vec4(filteredGi / max(giWeightSum, 1e-4), centerGi.a) : vec4(0.0));
	#endif

	#if VOLUMETRICS >= 2
	imageStore(noise_vol_history_img, halfPixel, filteredVol / max(volWeightSum, 1e-4));
	#endif

	#if AO == 2
	imageStore(noise_ao_history_img, halfPixel,
		hasCenterNormal ? vec4(aoAccum / max(aoWeightSum, 1e-4), centerAo.g, 0.0, 1.0) : vec4(1.0, 0.0, 0.0, 1.0));
	#endif
	#endif
}
