
uniform sampler2D colortex0;
uniform sampler2D colortex1;
uniform sampler2D colortex2;
uniform sampler2D depthtex1;
uniform sampler2D noisetex;
uniform sampler2D colortex3;
uniform sampler2D colortex4;
#define noiseCloudHeightMap colortex4
#if defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
uniform sampler2D noise_cloud_sampler;
uniform sampler2D noise_ssgi_history_sampler;
uniform sampler2D noise_vol_history_sampler;
uniform sampler2D noise_ao_history_sampler;
uniform usampler3D noise_voxel_geo_sampler;
uniform sampler3D noise_voxel_light_b_sampler;
#endif

uniform mat4 gbufferProjection;
uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelViewInverse;
uniform float far;
uniform vec3 fogColor;
uniform vec3 cameraPosition;
uniform float rainStrength;
uniform float frameTimeCounter;
uniform int frameCounter;
uniform float viewWidth;
uniform float viewHeight;
uniform vec3 sunPosition;
uniform mat4 gbufferModelView;
uniform vec3 shadowLightPosition;
uniform int heldBlockLightValue;
uniform int heldItemId;
uniform int heldBlockLightValue2;
uniform int heldItemId2;
#ifdef IS_IRIS
uniform vec3 relativeEyePosition;
#else
const vec3 relativeEyePosition = vec3(0.0);
#endif
uniform sampler2D shadowtex0;
uniform sampler2D shadowtex1;
uniform sampler2D shadowcolor0;
uniform mat4 shadowModelView;
uniform mat4 shadowProjection;

in vec2 texcoord;

#include "/lib/noise_common.glsl"
#include "/lib/noise_options.glsl"
#include "/lib/noise_clouds.glsl"
#include "/lib/dimensions/noise_nether.glsl"
#include "/lib/dimensions/noise_end.glsl"
#include "/lib/noise_render_scale.glsl"
#include "/lib/noise_voxel_lights.glsl"
#include "/lib/noise_hand_light.glsl"
#if VOLUMETRICS >= 2 || DEBUG_VIEW == 13
#include "/lib/noise_volumetrics.glsl"
#endif

/* RENDERTARGETS: 0,5 */
layout(location = 0) out vec4 color;
layout(location = 1) out vec4 opaqueScene;

vec3 projectAndDivide(mat4 projectionMatrix, vec3 position) {
	vec4 homogenousPosition = projectionMatrix * vec4(position, 1.0);
	return homogenousPosition.xyz / homogenousPosition.w;
}

float noiseFastLinearDepth(float depth) {
	float zNdc = depth * 2.0 - 1.0;
	float viewZ = gbufferProjectionInverse[2].z * zNdc + gbufferProjectionInverse[3].z;
	float viewW = gbufferProjectionInverse[2].w * zNdc + gbufferProjectionInverse[3].w;
	float safeW = abs(viewW) > 1e-6 ? viewW : (viewW < 0.0 ? -1e-6 : 1e-6);
	return abs(viewZ / safeW);
}

#if CONTACT_SHADOWS == 1 && !defined(NETHER)
float noiseScreenSpaceContactShadow(vec3 viewPos, vec3 viewNormal, vec3 lightDir, float linearZ) {
	if (linearZ > 48.0) return 1.0;
	float ndotl = dot(viewNormal, lightDir);
	if (ndotl <= 0.04) return 1.0;

	const float maxTrace = 1.85;
	const int steps = 8;
	vec3 rayStart = viewPos + viewNormal * (0.025 + linearZ * 0.0015);
	vec3 rayEnd = rayStart + lightDir * maxTrace;
	if (rayEnd.z > -0.05) {
		float tNear = (-0.05 - rayStart.z) / max(lightDir.z, 1e-4);
		if (tNear <= 0.05) return 1.0;
		rayEnd = rayStart + lightDir * min(maxTrace, tNear);
	}

	vec4 clip0 = gbufferProjection * vec4(rayStart, 1.0);
	vec4 clip1 = gbufferProjection * vec4(rayEnd, 1.0);
	vec2 fullSize = vec2(viewWidth, viewHeight);
	vec2 renderScale = noiseRenderScale2(fullSize);
	vec2 pixelSize = 1.0 / fullSize;
	vec2 minUv = pixelSize * 0.5;
	vec2 maxUv = renderScale - pixelSize * 0.5;
	float ign = fract(52.9829189 * fract(dot(floor(gl_FragCoord.xy), vec2(0.06711056, 0.00583715))));

	float shadowVis = 1.0;
	for (int i = 0; i < steps; ++i) {
		float f = (float(i) + 0.35 + 0.65 * ign) / float(steps);
		vec4 clip = mix(clip0, clip1, f);
		if (clip.w <= 1e-5) break;
		vec2 logUv = (clip.xy / clip.w) * 0.5 + 0.5;
		if (any(lessThan(logUv, vec2(0.005))) || any(greaterThan(logUv, vec2(0.995)))) break;
		vec2 physUv = clamp(logUv * renderScale, minUv, maxUv);
		float sampleDepth = textureLod(depthtex1, physUv, 0.0).r;
		if (sampleDepth >= 0.9999) continue;

		float hitZ = noiseFastLinearDepth(sampleDepth);
		float rayZ = -mix(rayStart.z, rayEnd.z, f);
		float diff = rayZ - hitZ;
		float thickness = 0.28 + (maxTrace / float(steps)) * 0.65;
		if (diff > 0.025 && diff < thickness) {
			float edgeDist = min(min(logUv.x, 1.0 - logUv.x), min(logUv.y, 1.0 - logUv.y));
			float edgeFade = smoothstep(0.01, 0.06, edgeDist);
			float distFade = 1.0 - smoothstep(32.0, 48.0, linearZ);
			shadowVis = 1.0 - 0.68 * edgeFade * distFade;
			break;
		}
	}
	return shadowVis;
}
#endif

vec4 noiseOpaqueExposureSource(vec3 hdrColor) {
	float luminance = clamp(dot(max(hdrColor, vec3(0.0)), NOISE_LUMA),
		0.00390625, 5.65685425);
	return vec4(hdrColor, log2(luminance));
}

#if CLOUD_QUALITY > 0 && CLOUD_RESOLUTION == 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
vec4 noiseReconstructCloudLayer(vec2 uv) {
	vec2 texelSize = 1.0 / vec2(textureSize(noise_cloud_sampler, 0));
	#if CLOUD_QUALITY == 1
	float radius = 0.70;
	float centerWeight = 0.20;
	#elif CLOUD_QUALITY == 2
	float radius = 0.56;
	float centerWeight = 0.36;
	#else
	float radius = 0.44;
	float centerWeight = 0.58;
	#endif
	vec2 offset = texelSize * radius;
	// Four bilinear diagonal taps form a compact tent reconstruction. It removes
	// one-texel raymarch misses without the ringing that a second sharpening
	// pass would introduce before the scene-wide EASU/RCAS pass.
	vec4 diagonalAverage = (
		texture(noise_cloud_sampler, uv + vec2(-offset.x, -offset.y)) +
		texture(noise_cloud_sampler, uv + vec2( offset.x, -offset.y)) +
		texture(noise_cloud_sampler, uv + vec2(-offset.x,  offset.y)) +
		texture(noise_cloud_sampler, uv + vec2( offset.x,  offset.y))) * 0.25;
	vec4 premultiplied = mix(diagonalAverage,
		texture(noise_cloud_sampler, uv), centerWeight);
	float alpha = clamp(premultiplied.a, 0.0, 1.0);
	vec3 straightColor = alpha > 0.0001
		? premultiplied.rgb / alpha : vec3(0.0);
	return vec4(straightColor, alpha);
}
#endif

float mistPattern(vec2 worldPosition) {
	float broadWave = sin(worldPosition.x * 0.035 + worldPosition.y * 0.021);
	float fineWave = sin(worldPosition.x * 0.082 - worldPosition.y * 0.057 + frameTimeCounter * 0.035);
	return 0.78 + broadWave * 0.14 + fineWave * 0.08;
}

#if VOLUMETRICS >= 2 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
vec4 noiseSampleVolumetrics2(vec2 logicalUv, float centerZ, bool isSky) {
	ivec2 volSize = textureSize(noise_vol_history_sampler, 0);
	vec2 volTexel = 1.0 / vec2(volSize);
	vec2 fullSize = vec2(viewWidth, viewHeight);
	vec2 renderScale = noiseRenderScale2(fullSize);
	vec2 pixelSize = 1.0 / fullSize;
	vec2 minPhys = pixelSize * 0.5;
	vec2 maxPhys = renderScale - pixelSize * 0.5;

	vec2 offsets[5] = vec2[5](
		vec2(0.0, 0.0),
		vec2(-volTexel.x, 0.0), vec2(volTexel.x, 0.0),
		vec2(0.0, -volTexel.y), vec2(0.0, volTexel.y)
	);
	vec4 accum = vec4(0.0);
	float weightSum = 0.0;
	for (int i = 0; i < 5; ++i) {
		vec2 tapLogUv = clamp(logicalUv + offsets[i],
			volTexel * 0.5, vec2(1.0) - volTexel * 0.5);
		vec2 tapPhysUv = clamp(tapLogUv * renderScale, minPhys, maxPhys);
		float tapDepth = textureLod(depthtex1, tapPhysUv, 0.0).r;
		bool tapSky = tapDepth >= 0.9999;
		if (tapSky != isSky) continue;
		float tapZ = tapSky ? 1000.0 : noiseFastLinearDepth(tapDepth);
		float depthRel = isSky ? 0.0 : abs(centerZ - tapZ) / max(centerZ * 0.10, 0.25);
		float w = (i == 0 ? 1.0 : 0.7) * exp(-depthRel * depthRel);
		accum += textureLod(noise_vol_history_sampler, tapLogUv, 0.0) * w;
		weightSum += w;
	}
	return weightSum > 1e-4
		? (accum / weightSum)
		: textureLod(noise_vol_history_sampler, clamp(logicalUv, volTexel * 0.5, vec2(1.0) - volTexel * 0.5), 0.0);
}
#endif

void main() {
	color = texture(colortex0, texcoord);
	vec2 logicalTexcoord = noiseUnjitterPhysicalUv(texcoord, vec2(viewWidth, viewHeight), frameCounter);

	// This pass runs before transparent terrain. Using depthtex1 therefore
	// fogs the solid world without applying the ground fog to water twice.
	float depth = texture(depthtex1, texcoord).r;
	if (depth >= 1.0) {
		#if DEBUG_VIEW > 0
		#if (DEBUG_VIEW == 10 || DEBUG_VIEW == 11 || DEBUG_VIEW == 12) && VOLUMETRICS >= 2 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
		vec4 dbgVolSky = noiseSampleVolumetrics2(logicalTexcoord, 1000.0, true);
		color.rgb = (DEBUG_VIEW == 12) ? vec3(dbgVolSky.a) : dbgVolSky.rgb;
		#else
		color.rgb = DEBUG_VIEW == 2 ? texture(colortex1, texcoord).rgb :
			(DEBUG_VIEW == 12 ? vec3(1.0) : vec3(0.0));
		#endif
		opaqueScene = noiseOpaqueExposureSource(color.rgb);
		return;
		#endif
		#ifdef END
		vec3 skyViewPosition = projectAndDivide(gbufferProjectionInverse,
			vec3(logicalTexcoord, 1.0) * 2.0 - 1.0);
		vec3 skyViewDirection = normalize(skyViewPosition);
		vec3 skyWorldDirection = normalize(mat3(gbufferModelViewInverse) * skyViewDirection);
		color.rgb = noiseEndSkyColor(skyWorldDirection, fogColor, frameTimeCounter);
		#if VOLUMETRICS >= 2 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
		color.rgb += noiseSampleVolumetrics2(logicalTexcoord, 1000.0, true).rgb;
		#endif
		opaqueScene = noiseOpaqueExposureSource(color.rgb);
		return;
		#elif defined(NETHER)
		#if VOLUMETRICS >= 2 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
		color.rgb += noiseSampleVolumetrics2(logicalTexcoord, 1000.0, true).rgb;
		#endif
		opaqueScene = noiseOpaqueExposureSource(color.rgb);
		return;
		#else
		float skyDaylight = noiseDaylight(sunPosition, gbufferModelView);
		#if CLOUD_QUALITY > 0
		#if CLOUD_RESOLUTION == 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
		vec4 cloudLayer = noiseReconstructCloudLayer(logicalTexcoord);
		#else
		vec3 skyViewDirection = normalize(projectAndDivide(gbufferProjectionInverse, vec3(logicalTexcoord, 1.0) * 2.0 - 1.0));
		vec3 skyWorldDirection = normalize(mat3(gbufferModelViewInverse) * skyViewDirection);
		vec3 sunWorldDirection = normalize(mat3(gbufferModelViewInverse) * sunPosition);
		vec4 cloudLayer = noiseCloudLayer(skyWorldDirection, cameraPosition, sunWorldDirection,
			skyDaylight, rainStrength, frameTimeCounter, gl_FragCoord.xy,
			frameCounter, false);
		#endif
		color.rgb = mix(color.rgb, cloudLayer.rgb, cloudLayer.a);
		#endif
		#if VOLUMETRICS >= 2 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
		color.rgb += noiseSampleVolumetrics2(logicalTexcoord, 1000.0, true).rgb;
		#endif
		opaqueScene = noiseOpaqueExposureSource(color.rgb);
		return;
		#endif
	}

	vec3 ndcPosition = vec3(logicalTexcoord, depth) * 2.0 - 1.0;
	vec3 viewPosition = projectAndDivide(gbufferProjectionInverse, ndcPosition);
	float distanceFraction = clamp(length(viewPosition) / far, 0.0, 1.0);
	vec3 playerPosition = (gbufferModelViewInverse * vec4(viewPosition, 1.0)).xyz;
	float worldHeight = playerPosition.y + cameraPosition.y;
	float daylight = noiseDaylight(sunPosition, gbufferModelView);
	float nightFactor = noiseNight(daylight);
	float surfaceBlockLight = 0.0;
	#if !defined NETHER && !defined END
	// The green g-buffer channel carries the actual surface skylight coordinate,
	// preventing distance fog from treating a sealed cave wall as outdoor air.
	// The blue channel carries block light and feeds the local glow below.
	vec2 surfaceLightMetadata = texture(colortex3, texcoord).gb;
	float surfaceSkylight = surfaceLightMetadata.x;
	float caveSkyVisibility = smoothstep(0.14, 0.82, surfaceSkylight);
	surfaceBlockLight = surfaceLightMetadata.y;
	#endif

	float occlusion = 0.0;
	#if AO == 2 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
	// Bilateral depth-aware & normal-aware upsample of half-resolution GTAO.
	vec4 aoCenterNormS = texture(colortex1, texcoord);
	if (aoCenterNormS.a > 0.5) {
		vec3 aoCenterN = noiseSafeNormalize(aoCenterNormS.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0));
		float aoCenterZ = max(-viewPosition.z, 0.05);
		ivec2 aoSize = textureSize(noise_ao_history_sampler, 0);
		vec2 aoTexel = 1.0 / vec2(aoSize);
		vec2 aoFullSize = vec2(viewWidth, viewHeight);
		vec2 aoRenderScale = noiseRenderScale2(aoFullSize);
		vec2 aoPixel = 1.0 / aoFullSize;
		vec2 minPhys = aoPixel * 0.5;
		vec2 maxPhys = aoRenderScale - aoPixel * 0.5;
		vec2 aoOffsets[5] = vec2[5](
			vec2(0.0, 0.0),
			vec2(-aoTexel.x, 0.0), vec2(aoTexel.x, 0.0),
			vec2(0.0, -aoTexel.y), vec2(0.0, aoTexel.y)
		);
		float aoSum = 0.0;
		float aoW = 0.0;
		for (int i = 0; i < 5; ++i) {
			vec2 tapLogUv = clamp(logicalTexcoord + aoOffsets[i], aoTexel * 0.5, vec2(1.0) - aoTexel * 0.5);
			vec2 tapPhysUv = clamp(tapLogUv * aoRenderScale, minPhys, maxPhys);
			float tapD = textureLod(depthtex1, tapPhysUv, 0.0).r;
			if (tapD >= 0.9999) continue;
			vec4 tapN = textureLod(colortex1, tapPhysUv, 0.0);
			if (tapN.a < 0.5) continue;
			vec3 tapWorldN = noiseSafeNormalize(tapN.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0));
			float nW = pow(max(dot(aoCenterN, tapWorldN), 0.0), 6.0);
			float tapZ = noiseFastLinearDepth(tapD);
			float dRel = abs(aoCenterZ - tapZ) / max(aoCenterZ * 0.08, 0.10);
			float w = (i == 0 ? 1.0 : 0.7) * nW * exp(-dRel * dRel);
			aoSum += textureLod(noise_ao_history_sampler, tapLogUv, 0.0).r * w;
			aoW += w;
		}
		float gtaoVis = aoW > 1e-4 ? (aoSum / aoW) : textureLod(noise_ao_history_sampler,
			clamp(logicalTexcoord, aoTexel * 0.5, vec2(1.0) - aoTexel * 0.5), 0.0).r;
		occlusion = clamp(1.0 - gtaoVis, 0.0, 1.0);
	}
	#ifdef NETHER
	color.rgb *= 1.0 - occlusion * 0.42;
	#elif defined(END)
	color.rgb *= 1.0 - occlusion * 0.36;
	#else
	color.rgb *= 1.0 - occlusion * mix(0.28, 0.48, daylight);
	#endif
	#elif AO >= 1
	// Distance-aware linear-depth screen-space AO (Fast SSAO / OptiFine fallback).
	vec2 viewSize = vec2(viewWidth, viewHeight);
	vec2 pixel = 1.0 / viewSize;
	vec2 renderScale = noiseRenderScale2(viewSize);
	float centerLinearDepth = max(-viewPosition.z, 0.05);
	float invHalfFovTan = 1.0 / max(abs(gbufferProjectionInverse[1][1]), 1e-4);
	float radiusY = clamp(0.85 * invHalfFovTan * 0.5 / centerLinearDepth,
		2.0 * pixel.y, 14.0 * pixel.y);
	vec2 aoRadius = vec2(radiusY * viewHeight / viewWidth, radiusY) * renderScale;
	float aoAngle = fract(52.9829189 * fract(dot(floor(gl_FragCoord.xy),
		vec2(0.06711056, 0.00583715)))) * 6.28318530718;
	vec2 aoAxis = vec2(cos(aoAngle), sin(aoAngle));
	vec2 aoPerp = vec2(-aoAxis.y, aoAxis.x);
	vec2 aoDirs[4] = vec2[4](aoAxis, -aoAxis, aoPerp, -aoPerp);
	float aoBias = 0.04 + centerLinearDepth * 0.004;
	for (int i = 0; i < 4; ++i) {
		vec2 tapUv = clamp(texcoord + aoDirs[i] * aoRadius,
			pixel * 0.5, renderScale - pixel * 0.5);
		float sampleDepth = texture(depthtex1, tapUv).r;
		if (sampleDepth < 0.9999) {
			float sampleLinearDepth = noiseFastLinearDepth(sampleDepth);
			float depthDelta = centerLinearDepth - sampleLinearDepth;
			float rangeCheck = 1.0 - smoothstep(0.75, 1.65, abs(depthDelta));
			occlusion += smoothstep(aoBias, aoBias + 0.65, depthDelta) * rangeCheck;
		}
	}
	float aoDistanceFade = 1.0 - smoothstep(64.0, 96.0, centerLinearDepth);
	occlusion = clamp(occlusion * 0.36 * aoDistanceFade, 0.0, 1.0);
	#ifdef NETHER
	color.rgb *= 1.0 - occlusion * 0.36;
	#elif defined(END)
	color.rgb *= 1.0 - occlusion * 0.30;
	#else
	color.rgb *= 1.0 - occlusion * mix(0.24, 0.44, daylight);
	#endif
	#endif

	float contactShadow = 1.0;
	#if CONTACT_SHADOWS == 1 && !defined(NETHER)
	vec4 csNormSample = texture(colortex1, texcoord);
	if (csNormSample.a > 0.5) {
		vec3 csWorldN = noiseSafeNormalize(csNormSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0));
		vec3 csViewN = noiseSafeNormalize(mat3(gbufferModelView) * csWorldN, vec3(0.0, 1.0, 0.0));
		vec3 csLightDir = noiseSafeNormalize(shadowLightPosition, vec3(0.0, 1.0, 0.0));
		float csRaw = noiseScreenSpaceContactShadow(viewPosition, csViewN, csLightDir, max(-viewPosition.z, 0.05));
		#if !defined(END)
		float csGate = smoothstep(0.15, 0.80, surfaceSkylight) * mix(0.40, 1.0, daylight);
		#else
		float csGate = 0.85;
		#endif
		contactShadow = mix(1.0, csRaw, csGate);
		// Apply only to direct lit scene before SSGI, Voxel, and Hand lighting.
		color.rgb *= contactShadow;
	}
	#endif

	#if SSGI > 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
	// Bilateral depth-aware & normal-aware upsample of spatially & temporally
	// denoised half-resolution SSGI (written by deferred1.csh).
	vec4 centerNormSample = texture(colortex1, texcoord);
	vec3 surfaceAlbedo = texture(colortex2, texcoord).rgb;
	vec3 indirectRadiance = vec3(0.0);
	float ssgiConfidence = 0.0;
	if (centerNormSample.a > 0.5) {
		vec3 centerWorldNormal = noiseSafeNormalize(centerNormSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0));
		float centerZ = max(-viewPosition.z, 0.05);
		ivec2 ssgiSize = textureSize(noise_ssgi_history_sampler, 0);
		vec2 ssgiTexel = 1.0 / vec2(ssgiSize);
		vec2 ssgiFullSize = vec2(viewWidth, viewHeight);
		vec2 ssgiRenderScale = noiseRenderScale2(ssgiFullSize);
		vec2 ssgiPixelSize = 1.0 / ssgiFullSize;
		vec2 minPhys = ssgiPixelSize * 0.5;
		vec2 maxPhys = ssgiRenderScale - ssgiPixelSize * 0.5;

		vec2 ssgiOffsets[5] = vec2[5](
			vec2(0.0, 0.0),
			vec2(-ssgiTexel.x, 0.0), vec2(ssgiTexel.x, 0.0),
			vec2(0.0, -ssgiTexel.y), vec2(0.0, ssgiTexel.y)
		);
		vec3 ssgiAccum = vec3(0.0);
		float ssgiWeightSum = 0.0;
		for (int i = 0; i < 5; ++i) {
			vec2 tapLogUv = clamp(logicalTexcoord + ssgiOffsets[i],
				ssgiTexel * 0.5, vec2(1.0) - ssgiTexel * 0.5);
			vec2 tapPhysUv = clamp(tapLogUv * ssgiRenderScale, minPhys, maxPhys);
			float tapDepth = textureLod(depthtex1, tapPhysUv, 0.0).r;
			if (tapDepth >= 0.9999) continue;
			vec4 tapNorm = textureLod(colortex1, tapPhysUv, 0.0);
			if (tapNorm.a < 0.5) continue;
			vec3 tapWorldNormal = noiseSafeNormalize(tapNorm.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0));
			float normW = pow(max(dot(centerWorldNormal, tapWorldNormal), 0.0), 6.0);
			float tapZ = noiseFastLinearDepth(tapDepth);
			float depthRel = abs(centerZ - tapZ) / max(centerZ * 0.08, 0.10);
			float depthW = exp(-depthRel * depthRel);
			float w = (i == 0 ? 1.0 : 0.7) * normW * depthW;
			vec4 tapSsgi = textureLod(noise_ssgi_history_sampler, tapLogUv, 0.0);
			ssgiAccum += tapSsgi.rgb * w;
			if (i == 0) ssgiConfidence = clamp(tapSsgi.a * 16.0 / 12.0, 0.0, 1.0);
			ssgiWeightSum += w;
		}
		indirectRadiance = ssgiWeightSum > 1e-4
			? ssgiAccum / ssgiWeightSum
			: textureLod(noise_ssgi_history_sampler, clamp(logicalTexcoord, ssgiTexel * 0.5, vec2(1.0) - ssgiTexel * 0.5), 0.0).rgb;
		float indirectAo = 1.0;
		#if AO >= 1
		indirectAo = 1.0 - occlusion * 0.25;
		#endif
		color.rgb += indirectRadiance * surfaceAlbedo * (1.15 * float(SSGI_STRENGTH) * indirectAo);
	}
	#endif

	#if VOXEL_LIGHTING > 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
	vec3 voxelLight = vec3(0.0);
	float voxelGridMask = noiseVoxelGridMask(playerPosition, cameraPosition);
	if (voxelGridMask > 0.001) {
		vec4 voxNormSample = texture(colortex1, texcoord);
		vec3 voxWorldNormal = voxNormSample.a > 0.5
			? noiseSafeNormalize(voxNormSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0))
			: vec3(0.0, 1.0, 0.0);
		vec3 sampleWorldPos = playerPosition + cameraPosition + voxWorldNormal * 0.55;
		vec3 voxelUvw = clamp(noiseVoxelWorldToUvw(sampleWorldPos, cameraPosition),
			vec3(0.5 / NOISE_VOXEL_SIZE_F), vec3(1.0 - 0.5 / NOISE_VOXEL_SIZE_F));
		voxelLight = max(textureLod(noise_voxel_light_b_sampler, voxelUvw, 0.0).rgb, vec3(0.0));

		vec3 voxAlbedo = texture(colortex2, texcoord).rgb;
		float voxAo = 1.0;
		#if AO >= 1
		voxAo = 1.0 - occlusion * 0.30;
		#endif
		color.rgb += voxelLight * voxAlbedo * (0.78 * float(VOXEL_LIGHT_STRENGTH) * voxelGridMask * voxAo);
	}
	#endif

	#if HAND_LIGHT > 0
	vec4 handNormSample = texture(colortex1, texcoord);
	vec3 handWorldNormal = handNormSample.a > 0.5
		? noiseSafeNormalize(handNormSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0))
		: vec3(0.0, 1.0, 0.0);
	vec3 handAlbedo = texture(colortex2, texcoord).rgb;
	vec2 handFullSize = vec2(viewWidth, viewHeight);
	vec2 handRenderScale = noiseRenderScale2(handFullSize);
	vec3 handLight2 = noiseEvaluateHandLighting2(
		playerPosition, handWorldNormal, viewPosition, relativeEyePosition,
		gbufferModelView, gbufferModelViewInverse, gbufferProjection, gbufferProjectionInverse,
		depthtex1, handFullSize, handRenderScale,
		heldBlockLightValue, heldItemId, heldBlockLightValue2, heldItemId2);
	float handAo = 1.0;
	#if AO >= 1
	handAo = 1.0 - occlusion * 0.25;
	#endif
	color.rgb += handLight2 * handAlbedo * handAo;
	#endif

	#if DEBUG_VIEW == 1
	float contactShadow = 1.0;
	#if CONTACT_SHADOWS == 1 && !defined(NETHER)
	vec4 csNormSample = texture(colortex1, texcoord);
	if (csNormSample.a > 0.5) {
		vec3 csWorldN = noiseSafeNormalize(csNormSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0));
		vec3 csViewN = noiseSafeNormalize(mat3(gbufferModelView) * csWorldN, vec3(0.0, 1.0, 0.0));
		vec3 csLightDir = noiseSafeNormalize(shadowLightPosition, vec3(0.0, 1.0, 0.0));
		float csRaw = noiseScreenSpaceContactShadow(viewPosition, csViewN, csLightDir, max(-viewPosition.z, 0.05));
		#if !defined(END)
		float csGate = smoothstep(0.15, 0.80, surfaceSkylight) * mix(0.40, 1.0, daylight);
		#else
		float csGate = 0.85;
		#endif
		contactShadow = mix(1.0, csRaw, csGate);
		// Apply only to direct lit scene before SSGI, Voxel, and Hand lighting.
		color.rgb *= contactShadow;
	}
	#endif

	#if SSGI > 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
	color.rgb = indirectRadiance * surfaceAlbedo * (1.15 * float(SSGI_STRENGTH));
	#else
	color.rgb = vec3(0.0);
	#endif
	opaqueScene = noiseOpaqueExposureSource(color.rgb);
	return;
	#elif DEBUG_VIEW == 2
	color.rgb = texture(colortex1, texcoord).rgb;
	opaqueScene = noiseOpaqueExposureSource(color.rgb);
	return;
	#elif DEBUG_VIEW == 3
	color.rgb = texture(colortex2, texcoord).rgb;
	opaqueScene = noiseOpaqueExposureSource(color.rgb);
	return;
	#elif DEBUG_VIEW == 4
	float contactShadow = 1.0;
	#if CONTACT_SHADOWS == 1 && !defined(NETHER)
	vec4 csNormSample = texture(colortex1, texcoord);
	if (csNormSample.a > 0.5) {
		vec3 csWorldN = noiseSafeNormalize(csNormSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0));
		vec3 csViewN = noiseSafeNormalize(mat3(gbufferModelView) * csWorldN, vec3(0.0, 1.0, 0.0));
		vec3 csLightDir = noiseSafeNormalize(shadowLightPosition, vec3(0.0, 1.0, 0.0));
		float csRaw = noiseScreenSpaceContactShadow(viewPosition, csViewN, csLightDir, max(-viewPosition.z, 0.05));
		#if !defined(END)
		float csGate = smoothstep(0.15, 0.80, surfaceSkylight) * mix(0.40, 1.0, daylight);
		#else
		float csGate = 0.85;
		#endif
		contactShadow = mix(1.0, csRaw, csGate);
		// Apply only to direct lit scene before SSGI, Voxel, and Hand lighting.
		color.rgb *= contactShadow;
	}
	#endif

	#if SSGI > 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
	color.rgb = indirectRadiance;
	#else
	color.rgb = vec3(0.0);
	#endif
	opaqueScene = noiseOpaqueExposureSource(color.rgb);
	return;
	#elif DEBUG_VIEW == 5
	float contactShadow = 1.0;
	#if CONTACT_SHADOWS == 1 && !defined(NETHER)
	vec4 csNormSample = texture(colortex1, texcoord);
	if (csNormSample.a > 0.5) {
		vec3 csWorldN = noiseSafeNormalize(csNormSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0));
		vec3 csViewN = noiseSafeNormalize(mat3(gbufferModelView) * csWorldN, vec3(0.0, 1.0, 0.0));
		vec3 csLightDir = noiseSafeNormalize(shadowLightPosition, vec3(0.0, 1.0, 0.0));
		float csRaw = noiseScreenSpaceContactShadow(viewPosition, csViewN, csLightDir, max(-viewPosition.z, 0.05));
		#if !defined(END)
		float csGate = smoothstep(0.15, 0.80, surfaceSkylight) * mix(0.40, 1.0, daylight);
		#else
		float csGate = 0.85;
		#endif
		contactShadow = mix(1.0, csRaw, csGate);
		// Apply only to direct lit scene before SSGI, Voxel, and Hand lighting.
		color.rgb *= contactShadow;
	}
	#endif

	#if SSGI > 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
	color.rgb = mix(vec3(0.90, 0.15, 0.10), vec3(0.15, 0.90, 0.25), ssgiConfidence);
	#else
	color.rgb = vec3(0.0);
	#endif
	opaqueScene = noiseOpaqueExposureSource(color.rgb);
	return;
	#elif DEBUG_VIEW == 6
	#if VOXEL_LIGHTING > 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
	color.rgb = voxelLight * texture(colortex2, texcoord).rgb * float(VOXEL_LIGHT_STRENGTH);
	#else
	color.rgb = vec3(0.0);
	#endif
	opaqueScene = noiseOpaqueExposureSource(color.rgb);
	return;
	#elif DEBUG_VIEW == 7
	#if VOXEL_LIGHTING > 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
	vec4 dbgNorm7 = texture(colortex1, texcoord);
	vec3 dbgWorldN7 = dbgNorm7.a > 0.5 ? noiseSafeNormalize(dbgNorm7.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0)) : vec3(0.0, 1.0, 0.0);
	vec3 srcUvw = clamp(noiseVoxelWorldToUvw(playerPosition + cameraPosition - dbgWorldN7 * 0.25, cameraPosition),
		vec3(0.0), vec3(0.9999));
	ivec3 srcCoord = clamp(ivec3(floor(srcUvw * NOISE_VOXEL_SIZE_F)), ivec3(0), ivec3(NOISE_VOXEL_SIZE - 1));
	uint srcPacked = texelFetch(noise_voxel_geo_sampler, srcCoord, 0).r;
	int srcId = int(srcPacked >> 8u);
	color.rgb = srcId > 0 ? noiseVoxelLightEmission(srcId) : vec3(0.0);
	#else
	color.rgb = vec3(0.0);
	#endif
	opaqueScene = noiseOpaqueExposureSource(color.rgb);
	return;
	#elif DEBUG_VIEW == 8
	#if VOXEL_LIGHTING > 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
	vec4 dbgNorm8 = texture(colortex1, texcoord);
	vec3 dbgWorldN8 = dbgNorm8.a > 0.5 ? noiseSafeNormalize(dbgNorm8.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0)) : vec3(0.0, 1.0, 0.0);
	vec3 occUvw = clamp(noiseVoxelWorldToUvw(playerPosition + cameraPosition - dbgWorldN8 * 0.25, cameraPosition),
		vec3(0.0), vec3(0.9999));
	ivec3 occCoord = clamp(ivec3(floor(occUvw * NOISE_VOXEL_SIZE_F)), ivec3(0), ivec3(NOISE_VOXEL_SIZE - 1));
	uint occPacked = texelFetch(noise_voxel_geo_sampler, occCoord, 0).r;
	float occVal = float(occPacked & 1u);
	color.rgb = vec3(occVal);
	#else
	color.rgb = vec3(0.0);
	#endif
	opaqueScene = noiseOpaqueExposureSource(color.rgb);
	return;
	#elif DEBUG_VIEW == 9
	#if VOXEL_LIGHTING > 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
	color.rgb = mix(vec3(0.85, 0.15, 0.10), vec3(0.15, 0.85, 0.25), voxelGridMask);
	#else
	color.rgb = vec3(0.0);
	#endif
	opaqueScene = noiseOpaqueExposureSource(color.rgb);
	return;
	#endif

	#ifdef NETHER
	vec3 absoluteWorldPosition = playerPosition + cameraPosition;
	#if FOG_QUALITY == 0
	float fogAmount = 0.0;
	#elif FOG_QUALITY == 1
	float fogAmount = 1.0 - exp(-pow(distanceFraction * 1.18, 1.48) * 0.92);
	#else
	float fogAmount = noiseNetherFogAmount(distanceFraction,
		absoluteWorldPosition, frameTimeCounter);
	#endif
	vec3 atmosphere = noiseNetherAtmosphereColor(fogColor);
	color.rgb = mix(color.rgb, atmosphere, fogAmount);

	#if VOLUMETRICS == 1
	float smokeDensity = noiseNetherSmoke(absoluteWorldPosition, frameTimeCounter);
	float lavaSeaGlow = 1.0 - smoothstep(30.0, 72.0, worldHeight);
	float volumeStrength = 0.075;
	color.rgb += atmosphere * fogAmount * smokeDensity * volumeStrength;
	color.rgb += vec3(0.30, 0.022, 0.002) * lavaSeaGlow
		* fogAmount * smokeDensity * volumeStrength;
	#endif
	#elif defined(END)
	vec3 absoluteWorldPosition = playerPosition + cameraPosition;
	#if FOG_QUALITY == 0
	float fogAmount = 0.0;
	#elif FOG_QUALITY == 1
	float fogAmount = 1.0 - exp(-pow(max(distanceFraction - 0.04, 0.0) * 1.04, 1.85) * 0.58);
	#else
	float fogAmount = noiseEndFogAmount(distanceFraction, absoluteWorldPosition);
	#endif
	vec3 atmosphere = noiseEndAtmosphereColor(fogColor);
	color.rgb = mix(color.rgb, atmosphere, fogAmount);

	#if VOLUMETRICS == 1
	float lowerVoid = 1.0 - smoothstep(38.0, 72.0, worldHeight);
	float voidPulse = sin(absoluteWorldPosition.x * 0.008
		- absoluteWorldPosition.z * 0.011 + frameTimeCounter * 0.035) * 0.5 + 0.5;
	float volumeStrength = 0.045;
	color.rgb += atmosphere * fogAmount * volumeStrength;
	color.rgb += vec3(0.020, 0.014, 0.072) * lowerVoid
		* fogAmount * mix(0.55, 1.0, voidPulse) * volumeStrength;
	#endif
	#else
	// Exponential-squared extinction has no visible start line: density builds
	// continuously along the view ray and scales with the render distance.
	float weatherDensity = 0.64 + rainStrength * 0.92 + nightFactor * 0.48;
	float heightFog = exp(-max(worldHeight - 63.0, 0.0) * 0.065);
	float heightDensity = mix(0.32, 1.0, heightFog);

	// A second, low-lying mist layer makes valleys and riverbanks feel denser
	// than hilltops. It stays fixed in world space and drifts only subtly.
	vec2 worldPosition = playerPosition.xz + cameraPosition.xz;
	float lowMist = exp(-abs(worldHeight - 63.0) * 0.085);
	float distantMist = smoothstep(0.12, 0.82, distanceFraction);
	float layeredMist = lowMist * distantMist * mistPattern(worldPosition);

	#if FOG_QUALITY == 0
	float fogAmount = 0.0;
	#elif FOG_QUALITY == 1
	float fogAmount = 1.0 - exp(-pow(distanceFraction * 0.92, 2.0) * weatherDensity * heightDensity);
	#else
	float opticalDepth = pow(distanceFraction * 1.24, 2.0) * weatherDensity * heightDensity;
	opticalDepth += layeredMist * (0.16 + rainStrength * 0.36);
	float fogAmount = 1.0 - exp(-opticalDepth);
	#endif
	vec3 atmosphere = noiseAtmosphereColor(fogColor, daylight, rainStrength);
	fogAmount = clamp(fogAmount + nightFactor * smoothstep(0.16, 0.90, distanceFraction) * 0.12, 0.0, 1.0);
	// Outdoors the authored blue-grey haze is unchanged. Underground, distance
	// still removes contrast through extinction but contributes almost no sky
	// radiance, so a deeper cavity becomes darker instead of glowing blue.
	float caveFogAmount = fogAmount * mix(0.34, 1.0, caveSkyVisibility);
	vec3 caveAtmosphere = atmosphere * caveSkyVisibility * caveSkyVisibility;
	color.rgb = mix(color.rgb, caveAtmosphere, caveFogAmount);

	#if VOLUMETRICS == 1
	// A cheap forward-scattering term makes sunlit haze visible in daytime.
	vec3 viewRay = normalize(viewPosition);
	float forwardScatter = pow(max(dot(-viewRay, normalize(sunPosition)), 0.0), 8.0);
	float volumeStrength = 0.055;
	color.rgb += vec3(1.0, 0.79, 0.52) * forwardScatter * fogAmount
		* daylight * volumeStrength * caveSkyVisibility * caveSkyVisibility;

	// Warm block light bleeding into the surrounding air, brightest right at the
	// lit surface. Kept mostly independent of distance fog -- which is close to
	// zero right next to the camera -- so a torch reads as a small glowing
	// pocket immediately around it, not only once real haze appears at range.
	float localGlowDarkness = mix(1.0, 0.30, daylight);
	float localGlowStrength = surfaceBlockLight * surfaceBlockLight *
		localGlowDarkness * mix(0.55, 1.0, caveFogAmount);
	color.rgb += vec3(1.00, 0.55, 0.28) * localGlowStrength * 0.55;
	#endif
	#endif

	vec4 vol2Sample = vec4(0.0, 0.0, 0.0, 1.0);
	#if VOLUMETRICS >= 2 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
	vol2Sample = noiseSampleVolumetrics2(logicalTexcoord, max(-viewPosition.z, 0.05), false);
	color.rgb += vol2Sample.rgb;
	#endif

	#if HAND_LIGHT > 0
	vec4 handNormSample = texture(colortex1, texcoord);
	vec3 handWorldNormal = handNormSample.a > 0.5
		? noiseSafeNormalize(handNormSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0))
		: vec3(0.0, 1.0, 0.0);
	vec3 handAlbedo = texture(colortex2, texcoord).rgb;
	vec2 handFullSize = vec2(viewWidth, viewHeight);
	vec2 handRenderScale = noiseRenderScale2(handFullSize);
	vec3 handLight2 = noiseEvaluateHandLighting2(
		playerPosition, handWorldNormal, viewPosition, relativeEyePosition,
		gbufferModelView, gbufferModelViewInverse, gbufferProjection, gbufferProjectionInverse,
		depthtex1, handFullSize, handRenderScale,
		heldBlockLightValue, heldItemId, heldBlockLightValue2, heldItemId2);
	float handAo = 1.0;
	#if AO >= 1
	handAo = 1.0 - occlusion * 0.25;
	#endif
	color.rgb += handLight2 * handAlbedo * handAo;
	#endif

	#if DEBUG_VIEW == 10
	color.rgb = vol2Sample.rgb;
	opaqueScene = noiseOpaqueExposureSource(color.rgb);
	return;
	#elif DEBUG_VIEW == 11
	color.rgb = vol2Sample.rgb;
	opaqueScene = noiseOpaqueExposureSource(color.rgb);
	return;
	#elif DEBUG_VIEW == 12
	color.rgb = vec3(vol2Sample.a);
	opaqueScene = noiseOpaqueExposureSource(color.rgb);
	return;
	#elif DEBUG_VIEW == 13
	float dbgFogDensity = noiseVolumetricDensity(playerPosition + cameraPosition,
		daylight, rainStrength, frameTimeCounter);
	color.rgb = vec3(clamp(dbgFogDensity * 220.0, 0.0, 1.0));
	opaqueScene = noiseOpaqueExposureSource(color.rgb);
	return;
	#elif DEBUG_VIEW == 14
	color.rgb = vec3(surfaceBlockLight);
	opaqueScene = noiseOpaqueExposureSource(color.rgb);
	return;
	#elif DEBUG_VIEW == 15
	#if HAND_LIGHT > 0
	color.rgb = handLight2 * handAlbedo;
	#else
	color.rgb = vec3(0.0);
	#endif
	opaqueScene = noiseOpaqueExposureSource(color.rgb);
	return;
	#elif DEBUG_VIEW == 16
	color.rgb = vec3(1.0 - occlusion);
	opaqueScene = noiseOpaqueExposureSource(color.rgb);
	return;
	#elif DEBUG_VIEW == 17
	color.rgb = vec3(contactShadow);
	opaqueScene = noiseOpaqueExposureSource(color.rgb);
	return;
	#endif

	// Keep a read-only copy of the fully lit opaque world. Transparent water
	// is drawn after this pass and can safely sample this frozen scene.
	opaqueScene = noiseOpaqueExposureSource(color.rgb);

}
