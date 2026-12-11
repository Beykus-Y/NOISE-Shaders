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
layout(rg16f) writeonly uniform image2D noise_ao_img;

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
	// One source-pixel halo covers the bilinear reconstruction footprint and
	// prevents a low-resolution terrain sample from punching a hole in clouds
	// immediately beside a silhouette.
	for (int y = -1; y <= 2; ++y) {
		for (int x = -1; x <= 2; ++x) {
			ivec2 tapPixel = clamp(basePixel + ivec2(x, y),
				ivec2(0), sceneSize - 1);
			if (texelFetch(depthtex1, tapPixel, 0).r >= 0.999999) return true;
		}
	}
	return false;
}

void main() {
	ivec2 halfPixel = ivec2(gl_GlobalInvocationID.xy);
	vec2 fullSize = vec2(viewWidth, viewHeight);

	#if CLOUD_QUALITY > 0 && CLOUD_RESOLUTION == 0 && !defined(NETHER) && !defined(END)
	ivec2 cloudSize = imageSize(noise_cloud_img);
	if (all(lessThan(halfPixel, cloudSize))) {
		ivec2 fullSizeI = ivec2(viewWidth, viewHeight);
		vec2 cloudLogicalUv = (vec2(halfPixel) + 0.5) / vec2(cloudSize);
		if (!noiseCloudPixelCanSeeSky(cloudLogicalUv, fullSizeI)) {
			imageStore(noise_cloud_img, halfPixel, vec4(0.0));
		} else {
			vec3 skyViewDirection = normalize(noiseCloudProjectAndDivide(
				gbufferProjectionInverse, vec3(cloudLogicalUv, 1.0) * 2.0 - 1.0));
			vec3 skyWorldDirection = normalize(mat3(gbufferModelViewInverse) * skyViewDirection);
			vec3 sunWorldDirection = normalize(mat3(gbufferModelViewInverse) * sunPosition);
			float skyDaylight = noiseDaylight(sunPosition, gbufferModelView);
			vec4 cloudLayer = noiseCloudLayer(skyWorldDirection, cameraPosition,
				sunWorldDirection, skyDaylight, rainStrength, frameTimeCounter,
				vec2(halfPixel) + 0.5, frameCounter, false);
			imageStore(noise_cloud_img, halfPixel,
				vec4(cloudLayer.rgb * cloudLayer.a, cloudLayer.a));
		}
	}
	#endif

	#if SSGI > 0
	ivec2 ssgiSize = imageSize(noise_ssgi_img);
	if (all(lessThan(halfPixel, ssgiSize))) {
		vec2 renderScale = noiseRenderScale2(fullSize);
		vec2 fullPixelSize = 1.0 / fullSize;
		vec2 logicalUv = (vec2(halfPixel) + 0.5) / vec2(ssgiSize);
		vec2 physicalUv = clamp(logicalUv * renderScale,
			fullPixelSize * 0.5, renderScale - fullPixelSize * 0.5);

		float centerDepth = textureLod(depthtex1, physicalUv, 0.0).r;
		if (centerDepth >= 0.9999) {
			imageStore(noise_ssgi_img, halfPixel, vec4(0.0));
		} else {

		vec4 ssgiTrace = noiseTraceSsgi(colortex0, colortex1, depthtex1,
			gbufferProjection, gbufferProjectionInverse, gbufferModelView,
			logicalUv, vec2(halfPixel) + 0.5, fullSize, renderScale, frameCounter);
		#if DEBUG_VIEW == 4
		vec3 rawGi = vec3(ssgiTrace.a);
		#else
		vec3 rawGi = ssgiTrace.rgb;
		#endif

		// Temporal reprojection for half-resolution SSGI.
		vec3 viewPos = noiseSsgiReconstructViewPos(gbufferProjectionInverse, logicalUv, centerDepth);
		vec3 absolutePos = (gbufferModelViewInverse * vec4(viewPos, 1.0)).xyz + cameraPosition;
		vec4 prevClip = gbufferPreviousProjection * gbufferPreviousModelView *
			vec4(absolutePos - previousCameraPosition, 1.0);

		bool validHistory = prevClip.w > 1e-5 && frameCounter > 1;
		vec3 prevNdc = prevClip.xyz / max(abs(prevClip.w), 1e-6);
		vec2 historyUv = prevNdc.xy * 0.5 + 0.5;
		vec2 halfTexel = 0.5 / vec2(ssgiSize);
		validHistory = validHistory && all(greaterThan(historyUv, halfTexel));
		validHistory = validHistory && all(lessThan(historyUv, vec2(1.0) - halfTexel));
		validHistory = validHistory && length(cameraPosition - previousCameraPosition) < 8.0;
		float projDelta = length(gbufferProjection[0] - gbufferPreviousProjection[0])
			+ length(gbufferProjection[1] - gbufferPreviousProjection[1])
			+ length(gbufferProjection[2] - gbufferPreviousProjection[2]);
		validHistory = validHistory && projDelta < 1e-5;

		vec2 safeHistoryUv = clamp(historyUv, halfTexel, vec2(1.0) - halfTexel);
		vec4 historySample = textureLod(noise_ssgi_history_sampler, safeHistoryUv, 0.0);
		float prevDepth = textureLod(noise_ssgi_depth_sampler, safeHistoryUv, 0.0).r;
		float prevLinearZ = noiseSsgiLinearDepth(gbufferProjectionInverse, prevDepth);
		float expectedPrevLinearZ = noiseSsgiLinearDepth(gbufferProjectionInverse, prevNdc.z * 0.5 + 0.5);
		float disocclusionTol = 0.12 + expectedPrevLinearZ * 0.045;
		validHistory = validHistory && prevDepth < 0.9999 &&
			abs(prevLinearZ - expectedPrevLinearZ) < disocclusionTol;

		float motion = length(historyUv - logicalUv);
		float motionConfidence = 1.0 - smoothstep(0.004, 0.075, motion);
		float prevSamples = clamp(historySample.a * 16.0, 0.0, 12.0);
		float retainedSamples = validHistory ? min(prevSamples * motionConfidence, 11.0) : 0.0;
		float totalSamples = retainedSamples + 1.0;
		float historyWeight = retainedSamples / totalSamples;
		vec3 accumulatedGi = mix(rawGi, max(historySample.rgb, vec3(0.0)), historyWeight);
		imageStore(noise_ssgi_img, halfPixel,
			vec4(accumulatedGi, clamp(totalSamples / 16.0, 0.0, 1.0)));
		}
	}
	#endif

	#if VOLUMETRICS >= 2
	ivec2 volSize = imageSize(noise_vol_img);
	if (all(lessThan(halfPixel, volSize))) {
		vec2 volRenderScale = noiseRenderScale2(fullSize);
		vec2 volFullPixelSize = 1.0 / fullSize;
		vec2 volLogicalUv = (vec2(halfPixel) + 0.5) / vec2(volSize);
		vec2 volPhysicalUv = clamp(volLogicalUv * volRenderScale,
			volFullPixelSize * 0.5, volRenderScale - volFullPixelSize * 0.5);

		float volDepth = textureLod(depthtex1, volPhysicalUv, 0.0).r;
		bool volSky = volDepth >= 0.9999;
		vec3 volViewPos = noiseSsgiReconstructViewPos(gbufferProjectionInverse,
			volLogicalUv, volSky ? 1.0 : volDepth);
		float volDaylight = noiseDaylight(sunPosition, gbufferModelView);

		vec3 voxelOnlyScatter;
		vec4 volResult = noiseIntegrateVolumetricLight2(
			volViewPos, cameraPosition, gbufferModelViewInverse, gbufferModelView,
			shadowtex0, shadowtex1, shadowcolor0, noise_voxel_light_b_sampler,
			shadowProjection, shadowModelView, sunPosition, shadowLightPosition,
			far, volDaylight, rainStrength, frameTimeCounter, frameCounter,
			vec2(halfPixel) + 0.5, voxelOnlyScatter);

		#if DEBUG_VIEW == 11
		volResult.rgb = voxelOnlyScatter;
		#endif

		#if VOLUMETRIC_TEMPORAL == 1 && DEBUG_VIEW != 11
		vec4 prevVolClip;
		if (volSky) {
			vec3 worldDir = normalize(mat3(gbufferModelViewInverse) * normalize(volViewPos));
			vec3 prevViewDir = mat3(gbufferPreviousModelView) * worldDir;
			prevVolClip = gbufferPreviousProjection * vec4(prevViewDir, 0.0);
		} else {
			vec3 absPos = (gbufferModelViewInverse * vec4(volViewPos, 1.0)).xyz + cameraPosition;
			prevVolClip = gbufferPreviousProjection * gbufferPreviousModelView *
				vec4(absPos - previousCameraPosition, 1.0);
		}
		bool validVolHist = prevVolClip.w > 1e-5 && frameCounter > 1;
		vec3 prevVolNdc = prevVolClip.xyz / max(abs(prevVolClip.w), 1e-6);
		vec2 volHistUv = prevVolNdc.xy * 0.5 + 0.5;
		vec2 volHalfTexel = 0.5 / vec2(volSize);
		validVolHist = validVolHist && all(greaterThan(volHistUv, volHalfTexel));
		validVolHist = validVolHist && all(lessThan(volHistUv, vec2(1.0) - volHalfTexel));
		validVolHist = validVolHist && length(cameraPosition - previousCameraPosition) < 8.0;
		float volProjDelta = length(gbufferProjection[0] - gbufferPreviousProjection[0])
			+ length(gbufferProjection[1] - gbufferPreviousProjection[1])
			+ length(gbufferProjection[2] - gbufferPreviousProjection[2]);
		validVolHist = validVolHist && volProjDelta < 1e-5;

		vec2 safeVolHistUv = clamp(volHistUv, volHalfTexel, vec2(1.0) - volHalfTexel);
		float prevVolDepth = textureLod(noise_ssgi_depth_sampler, safeVolHistUv, 0.0).r;
		if (volSky) {
			validVolHist = validVolHist && (prevVolDepth >= 0.9999);
		} else {
			float prevVolZ = noiseSsgiLinearDepth(gbufferProjectionInverse, prevVolDepth);
			float expVolZ = noiseSsgiLinearDepth(gbufferProjectionInverse, prevVolNdc.z * 0.5 + 0.5);
			validVolHist = validVolHist && prevVolDepth < 0.9999 &&
				abs(prevVolZ - expVolZ) < (0.25 + expVolZ * 0.08);
		}

		if (validVolHist) {
			float volMotion = length(volHistUv - volLogicalUv);
			float volMotionConf = 1.0 - smoothstep(0.005, 0.08, volMotion);
			float histWeight = 0.78 * volMotionConf;
			vec4 prevVol = textureLod(noise_vol_history_sampler, safeVolHistUv, 0.0);
			volResult = mix(volResult, max(prevVol, vec4(0.0)), histWeight);
		}
		#endif

		imageStore(noise_vol_img, halfPixel, volResult);
	}
	#endif

	#if AO == 2
	ivec2 aoSize = imageSize(noise_ao_img);
	if (all(lessThan(halfPixel, aoSize))) {
		vec2 aoRenderScale = noiseRenderScale2(fullSize);
		vec2 aoFullPixel = 1.0 / fullSize;
		vec2 aoLogicalUv = (vec2(halfPixel) + 0.5) / vec2(aoSize);
		vec2 aoPhysicalUv = clamp(aoLogicalUv * aoRenderScale,
			aoFullPixel * 0.5, aoRenderScale - aoFullPixel * 0.5);
		float aoDepth = textureLod(depthtex1, aoPhysicalUv, 0.0).r;
		if (aoDepth >= 0.9999) {
			imageStore(noise_ao_img, halfPixel, vec4(1.0, 0.0, 0.0, 1.0));
		} else {
			float rawAoVis = noiseComputeGtao(depthtex1, colortex1,
				gbufferProjection, gbufferProjectionInverse, gbufferModelView,
				aoLogicalUv, vec2(halfPixel) + 0.5, fullSize, aoRenderScale, frameCounter);

			vec3 aoViewPos = noiseSsgiReconstructViewPos(gbufferProjectionInverse, aoLogicalUv, aoDepth);
			vec3 aoAbsPos = (gbufferModelViewInverse * vec4(aoViewPos, 1.0)).xyz + cameraPosition;
			vec4 aoPrevClip = gbufferPreviousProjection * gbufferPreviousModelView *
				vec4(aoAbsPos - previousCameraPosition, 1.0);
			bool validAoHist = aoPrevClip.w > 1e-5 && frameCounter > 1;
			vec3 aoPrevNdc = aoPrevClip.xyz / max(abs(aoPrevClip.w), 1e-6);
			vec2 aoHistUv = aoPrevNdc.xy * 0.5 + 0.5;
			vec2 aoHalfTexel = 0.5 / vec2(aoSize);
			validAoHist = validAoHist && all(greaterThan(aoHistUv, aoHalfTexel));
			validAoHist = validAoHist && all(lessThan(aoHistUv, vec2(1.0) - aoHalfTexel));
			validAoHist = validAoHist && length(cameraPosition - previousCameraPosition) < 8.0;
			float aoProjDelta = length(gbufferProjection[0] - gbufferPreviousProjection[0])
				+ length(gbufferProjection[1] - gbufferPreviousProjection[1])
				+ length(gbufferProjection[2] - gbufferPreviousProjection[2]);
			validAoHist = validAoHist && aoProjDelta < 1e-5;

			vec2 safeAoHistUv = clamp(aoHistUv, aoHalfTexel, vec2(1.0) - aoHalfTexel);
			float prevAoDepth = textureLod(noise_ssgi_depth_sampler, safeAoHistUv, 0.0).r;
			float prevAoZ = noiseSsgiLinearDepth(gbufferProjectionInverse, prevAoDepth);
			float expAoZ = noiseSsgiLinearDepth(gbufferProjectionInverse, aoPrevNdc.z * 0.5 + 0.5);
			validAoHist = validAoHist && prevAoDepth < 0.9999 &&
				abs(prevAoZ - expAoZ) < (0.08 + expAoZ * 0.035);

			vec2 aoHist = textureLod(noise_ao_history_sampler, safeAoHistUv, 0.0).rg;
			float aoMotion = length(aoHistUv - aoLogicalUv);
			float aoMotionConf = 1.0 - smoothstep(0.004, 0.075, aoMotion);
			float prevAoSamples = clamp(aoHist.g * 16.0, 0.0, 8.0);
			float retainedAo = validAoHist ? min(prevAoSamples * aoMotionConf, 7.0) : 0.0;
			float totalAo = retainedAo + 1.0;
			float aoWeight = retainedAo / totalAo;
			float accumAo = mix(rawAoVis, clamp(aoHist.r, 0.0, 1.0), aoWeight);
			imageStore(noise_ao_img, halfPixel, vec4(accumAo, clamp(totalAo / 16.0, 0.0, 1.0), 0.0, 1.0));
		}
	}
	#endif
}
