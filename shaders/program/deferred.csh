uniform sampler2D noisetex;
uniform sampler2D colortex4;
#define noiseCloudHeightMap colortex4

#include "/lib/noise_common.glsl"
#include "/lib/noise_options.glsl"
#include "/lib/noise_render_scale.glsl"
#include "/lib/noise_clouds.glsl"
#include "/lib/noise_ssgi.glsl"
#include "/lib/noise_gtao.glsl"
#include "/lib/dimensions/noise_nether.glsl"
#include "/lib/noise_volumetrics.glsl"

#if (CLOUD_QUALITY > 0 && CLOUD_RESOLUTION == 0 && !defined(NETHER) && !defined(END)) || SSGI > 0 || VOLUMETRICS >= 2 || AO == 2
const vec2 workGroupsRender = vec2(0.5, 0.5);
#else
// Other dimensions never sample the cloud image. Keep the program valid while
// reducing their dispatch from half a screen to one harmless workgroup.
const ivec3 workGroups = ivec3(1, 1, 1);
#endif
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

uniform sampler2D colortex0;
uniform sampler2D colortex1;
uniform sampler2D depthtex1;
uniform sampler2D noise_ssgi_history_sampler;
uniform sampler2D noise_ssgi_depth_sampler;
uniform sampler2D noise_vol_history_sampler;
uniform sampler2D noise_ao_history_sampler;
uniform sampler2D shadowtex0;
uniform sampler2D shadowtex1;
uniform sampler2D shadowcolor0;
uniform sampler3D noise_voxel_light_b_sampler;
uniform mat4 shadowModelView;
uniform mat4 shadowProjection;
uniform mat4 gbufferProjection;
uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferModelView;
uniform mat4 gbufferPreviousProjection;
uniform mat4 gbufferPreviousModelView;
uniform vec3 cameraPosition;
uniform vec3 previousCameraPosition;
uniform vec3 sunPosition;
uniform vec3 shadowLightPosition;
uniform float far;
uniform float rainStrength;
uniform float frameTimeCounter;
uniform int frameCounter;
uniform float viewWidth;
uniform float viewHeight;

layout(rgba16f) writeonly uniform image2D noise_cloud_img;
layout(rgba16f) writeonly uniform image2D noise_ssgi_img;
layout(rgba16f) writeonly uniform image2D noise_vol_img;
layout(rg8) writeonly uniform image2D noise_ao_img;

vec3 noiseCloudProjectAndDivide(mat4 projectionMatrix, vec3 position) {
	vec4 homogeneousPosition = projectionMatrix * vec4(position, 1.0);
	float safeW = abs(homogeneousPosition.w) > 1e-6
		? homogeneousPosition.w
		: (homogeneousPosition.w < 0.0 ? -1e-6 : 1e-6);
	return homogeneousPosition.xyz / safeW;
}

bool noiseCloudPixelCanSeeSky(vec2 logicalUv, ivec2 fullSize) {
	ivec2 sceneSize = noiseRenderViewportSize(fullSize);
	vec2 sourcePosition = logicalUv * vec2(sceneSize) - 0.5;
	ivec2 basePixel = ivec2(floor(sourcePosition));
	ivec2 maxPixel = sceneSize - 1;
	// 5-tap halo check (center + 4 corners of the bilinear footprint) replaces
	// the 16-tap 4x4 loop while still protecting silhouettes.
	if (texelFetch(depthtex1, clamp(basePixel, ivec2(0), maxPixel), 0).r >= 0.999999) return true;
	if (texelFetch(depthtex1, clamp(basePixel + ivec2(-1, -1), ivec2(0), maxPixel), 0).r >= 0.999999) return true;
	if (texelFetch(depthtex1, clamp(basePixel + ivec2( 2, -1), ivec2(0), maxPixel), 0).r >= 0.999999) return true;
	if (texelFetch(depthtex1, clamp(basePixel + ivec2(-1,  2), ivec2(0), maxPixel), 0).r >= 0.999999) return true;
	if (texelFetch(depthtex1, clamp(basePixel + ivec2( 2,  2), ivec2(0), maxPixel), 0).r >= 0.999999) return true;
	return false;
}

void main() {
	ivec2 halfPixel = ivec2(gl_GlobalInvocationID.xy);
	vec2 fullSize = vec2(viewWidth, viewHeight);
	ivec2 fullSizeI = ivec2(viewWidth, viewHeight);
	float daylight = noiseDaylight(sunPosition, gbufferModelView);

	#if CLOUD_QUALITY > 0 && CLOUD_RESOLUTION == 0 && !defined(NETHER) && !defined(END)
	ivec2 cloudSize = imageSize(noise_cloud_img);
	if (all(lessThan(halfPixel, cloudSize))) {
		vec2 cloudLogicalUv = (vec2(halfPixel) + 0.5) / vec2(cloudSize);
		if (!noiseCloudPixelCanSeeSky(cloudLogicalUv, fullSizeI)) {
			imageStore(noise_cloud_img, halfPixel, vec4(0.0));
		} else {
			vec3 skyViewDirection = normalize(noiseCloudProjectAndDivide(
				gbufferProjectionInverse, vec3(cloudLogicalUv, 1.0) * 2.0 - 1.0));
			vec3 skyWorldDirection = normalize(mat3(gbufferModelViewInverse) * skyViewDirection);
			vec3 sunWorldDirection = normalize(mat3(gbufferModelViewInverse) * sunPosition);
			vec4 cloudLayer = noiseCloudLayer(skyWorldDirection, cameraPosition,
				sunWorldDirection, daylight, rainStrength, frameTimeCounter,
				vec2(halfPixel) + 0.5, frameCounter, false);
			imageStore(noise_cloud_img, halfPixel,
				vec4(cloudLayer.rgb * cloudLayer.a, cloudLayer.a));
		}
	}
	#endif

	#if SSGI > 0 || VOLUMETRICS >= 2 || AO == 2
	ivec2 halfSize = noiseHalfScene(ivec2(viewWidth, viewHeight), imageSize(noise_ssgi_img));
	if (any(greaterThanEqual(halfPixel, halfSize))) return;

	vec2 renderScale = noiseRenderScale2(fullSize);
	vec2 fullPixelSize = 1.0 / fullSize;
	vec2 logicalUv = (vec2(halfPixel) + 0.5) / vec2(halfSize);
	vec2 physicalUv = clamp(logicalUv * renderScale,
		fullPixelSize * 0.5, renderScale - fullPixelSize * 0.5);

	float centerDepth = textureLod(depthtex1, physicalUv, 0.0).r;
	bool isSky = centerDepth >= 0.9999;
	vec3 viewPos = noiseSsgiReconstructViewPos(gbufferProjectionInverse,
		logicalUv, isSky ? 1.0 : centerDepth);

	// Shared normal decode (used by SSGI and GTAO).
	#if SSGI > 0 || AO == 2
	vec4 centerNormSample = isSky ? vec4(0.0) : textureLod(colortex1, physicalUv, 0.0);
	bool hasNormal = !isSky && centerNormSample.a >= 0.5;
	vec3 centerWorldNormal = hasNormal
		? noiseSafeNormalize(centerNormSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0))
		: vec3(0.0, 1.0, 0.0);
	vec3 centerViewNormal = hasNormal
		? noiseSafeNormalize(mat3(gbufferModelView) * centerWorldNormal, vec3(0.0, 1.0, 0.0))
		: vec3(0.0, 1.0, 0.0);
	#endif

	// Shared temporal reprojection for SSGI, Volumetrics 2.0, and GTAO.
	vec4 prevClip;
	if (isSky) {
		vec3 worldDir = normalize(mat3(gbufferModelViewInverse) * normalize(viewPos));
		vec3 prevViewDir = mat3(gbufferPreviousModelView) * worldDir;
		prevClip = gbufferPreviousProjection * vec4(prevViewDir, 0.0);
	} else {
		vec3 previousRelative = (gbufferModelViewInverse * vec4(viewPos, 1.0)).xyz + (cameraPosition - previousCameraPosition);
		prevClip = gbufferPreviousProjection * gbufferPreviousModelView *
			vec4(previousRelative, 1.0);
	}

	float projDelta = length(gbufferProjection[0] - gbufferPreviousProjection[0])
		+ length(gbufferProjection[1] - gbufferPreviousProjection[1])
		+ length(gbufferProjection[2] - gbufferPreviousProjection[2]);
	bool validReproj = prevClip.w > 1e-5 && frameCounter > 1
		&& length(cameraPosition - previousCameraPosition) < 8.0
		&& projDelta < 1e-5;
	vec3 prevNdc = prevClip.xyz / max(abs(prevClip.w), 1e-6);
	vec2 historyUv = prevNdc.xy * 0.5 + 0.5;
	vec2 halfTexel = 0.5 / vec2(halfSize);
	validReproj = validReproj && all(greaterThan(historyUv, halfTexel))
		&& all(lessThan(historyUv, vec2(1.0) - halfTexel));

	vec2 safeHistoryUv = noiseActiveUv(historyUv, halfSize, imageSize(noise_ssgi_img));
	float prevDepth = validReproj ? texelFetch(noise_ssgi_depth_sampler, clamp(ivec2(historyUv * vec2(halfSize)), ivec2(0), halfSize - 1), 0).r : 1.0;
	float prevLinearZ = isSky ? 1000.0 : noiseSsgiLinearDepth(gbufferProjectionInverse, prevDepth);
	float expectedPrevLinearZ = isSky ? 1000.0 : noiseSsgiLinearDepth(gbufferProjectionInverse, prevNdc.z * 0.5 + 0.5);
	float historyDepthDiff = abs(prevLinearZ - expectedPrevLinearZ);
	float motion = length(historyUv - logicalUv);
	float motionConfidence = 1.0 - smoothstep(0.004, 0.075, motion);

	#if SSGI > 0
	if (!hasNormal) {
		imageStore(noise_ssgi_img, halfPixel, vec4(0.0));
	} else {
		float disocclusionTol = 0.12 + expectedPrevLinearZ * 0.045;
		bool validSsgiHist = validReproj && prevDepth < 0.9999 && historyDepthDiff < disocclusionTol;
		vec4 ssgiHistSample = (validSsgiHist ? textureLod(noise_ssgi_history_sampler, safeHistoryUv, 0.0) : vec4(0.0));
		if (any(isnan(ssgiHistSample)) || any(isinf(ssgiHistSample))) ssgiHistSample = vec4(0.0);
		float prevSamples = clamp(ssgiHistSample.a * 16.0, 0.0, 12.0);
		bool adaptiveReduce = validSsgiHist && prevSamples >= 6.0 && motionConfidence > 0.85;

		vec4 ssgiTrace = noiseTraceSsgi(colortex0, colortex1, depthtex1,
			gbufferProjection, gbufferProjectionInverse, gbufferModelView,
			viewPos, centerViewNormal,
			logicalUv, vec2(halfPixel) + 0.5, fullSize, renderScale, frameCounter, adaptiveReduce);
		#if DEBUG_VIEW == 4
		vec3 rawGi = vec3(ssgiTrace.a);
		#else
		vec3 rawGi = ssgiTrace.rgb;
		#endif

		float retainedSamples = validSsgiHist ? min(prevSamples * motionConfidence, 11.0) : 0.0;
		float totalSamples = retainedSamples + 1.0;
		float historyWeight = retainedSamples / totalSamples;
		vec3 accumulatedGi = mix(rawGi, clamp(ssgiHistSample.rgb, vec3(0.0), vec3(6.0)), historyWeight);
		imageStore(noise_ssgi_img, halfPixel,
			vec4(accumulatedGi, clamp(totalSamples / 16.0, 0.0, 1.0)));
	}
	#endif

	#if VOLUMETRICS >= 2
	{
		vec3 voxelOnlyScatter;
		vec4 volResult = noiseIntegrateVolumetricLight2(
			viewPos, cameraPosition, gbufferModelViewInverse, gbufferModelView,
			shadowtex0, shadowtex1, shadowcolor0, noise_voxel_light_b_sampler,
			shadowProjection, shadowModelView, sunPosition, shadowLightPosition,
			far, daylight, rainStrength, frameTimeCounter, frameCounter,
			vec2(halfPixel) + 0.5, voxelOnlyScatter);

		#if DEBUG_VIEW == 11
		volResult.rgb = voxelOnlyScatter;
		#endif

		#if VOLUMETRIC_TEMPORAL == 1 && DEBUG_VIEW != 11
		bool validVolHist = validReproj && (isSky
			? (prevDepth >= 0.9999)
			: (prevDepth < 0.9999 && historyDepthDiff < (0.25 + expectedPrevLinearZ * 0.08)));
		if (validVolHist) {
			float volMotionConf = 1.0 - smoothstep(0.005, 0.08, motion);
			vec4 prevVol = textureLod(noise_vol_history_sampler, safeHistoryUv, 0.0);
			if (!any(isnan(prevVol)) && !any(isinf(prevVol)))
				volResult = mix(volResult, clamp(prevVol, vec4(0.0), vec4(4.0, 4.0, 4.0, 1.0)), 0.78 * volMotionConf);
		}
		#endif

		imageStore(noise_vol_img, halfPixel, volResult);
	}
	#endif

	#if AO == 2
	if (!hasNormal) {
		imageStore(noise_ao_img, halfPixel, vec4(1.0, 0.0, 0.0, 1.0));
	} else {
		float rawAoVis = noiseComputeGtao(depthtex1, gbufferProjectionInverse,
			viewPos, centerViewNormal,
			logicalUv, vec2(halfPixel) + 0.5, fullSize, renderScale, frameCounter);

		bool validAoHist = validReproj && prevDepth < 0.9999 &&
			historyDepthDiff < (0.08 + expectedPrevLinearZ * 0.035);
		vec2 aoHist = (validAoHist ? textureLod(noise_ao_history_sampler, safeHistoryUv, 0.0) : vec4(0.0)).rg;
		float prevAoSamples = clamp(aoHist.g * 16.0, 0.0, 8.0);
		float retainedAo = validAoHist ? min(prevAoSamples * motionConfidence, 7.0) : 0.0;
		float totalAo = retainedAo + 1.0;
		float aoWeight = retainedAo / totalAo;
		float accumAo = mix(rawAoVis, clamp(aoHist.r, 0.0, 1.0), aoWeight);
		imageStore(noise_ao_img, halfPixel, vec4(accumAo, clamp(totalAo / 16.0, 0.0, 1.0), 0.0, 1.0));
	}
	#endif
	#endif
}
