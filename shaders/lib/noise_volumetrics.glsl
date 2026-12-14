// NOISE Volumetrics 2.0 — Half-resolution temporal/spatial volumetric raymarching
// with 64^3 colored voxel light scattering, Beer-Lambert transmittance, and
// dual-lobe Henyey-Greenstein sun/moon scattering.
#ifndef NOISE_VOLUMETRICS_GLSL
#define NOISE_VOLUMETRICS_GLSL

#include "/lib/noise_common.glsl"
#include "/lib/noise_options.glsl"
#include "/lib/noise_shadows.glsl"
#include "/lib/noise_voxel_lights.glsl"

float noiseVolumetricPhase(float cosineTheta, float anisotropy) {
	float g = clamp(anisotropy, -0.85, 0.85);
	float g2 = g * g;
	float forward = (1.0 - g2) / pow(max(1.0 + g2 - 2.0 * g * cosineTheta, 0.025), 1.5);
	const float gb = -0.18;
	float backward = (1.0 - gb * gb) / pow(max(1.0 + gb * gb - 2.0 * gb * cosineTheta, 0.05), 1.5);
	return mix(forward, backward, 0.14);
}

float noiseVolumetricDensity(
	vec3 worldPosition,
	float daylight,
	float rainStrength,
	float frameTimeCounter
) {
	#ifdef NETHER
	float smoke = noiseNetherSmoke(worldPosition, frameTimeCounter);
	float lavaLayer = 1.0 - smoothstep(31.0, 66.0, worldPosition.y);
	float ceilingLayer = smoothstep(92.0, 126.0, worldPosition.y);
	return (0.0032 + smoke * 0.0024) *
		(1.0 + lavaLayer * 0.65 + ceilingLayer * 0.34) * float(FOG_DENSITY);
	#elif defined(END)
	float lowerVoid = 1.0 - smoothstep(36.0, 74.0, worldPosition.y);
	float ribbon = sin(worldPosition.x * 0.010 - worldPosition.z * 0.013 +
		frameTimeCounter * 0.024) * 0.5 + 0.5;
	return (0.0012 + lowerVoid * mix(0.0012, 0.0025, ribbon)) * float(FOG_DENSITY);
	#else
	float nightFactor = noiseNight(daylight);
	float highAltitudeFade = exp(-max(worldPosition.y - 63.0, 0.0) * 0.048);
	float heightDensity = mix(0.22, 1.0, highAltitudeFade);
	float lowMist = exp(-abs(worldPosition.y - 63.0) * 0.070);
	float broadVariation = sin(worldPosition.x * 0.031 + worldPosition.z * 0.019 +
		frameTimeCounter * 0.020) * 0.5 + 0.5;
	float caveDepth = 1.0 - smoothstep(42.0, 62.0, worldPosition.y);
	float baseDensity = (0.00078 + rainStrength * 0.0024 +
		nightFactor * 0.00034) * heightDensity;
	float mist = lowMist * mix(0.00028, 0.00115, broadVariation) * (1.0 + rainStrength * 1.40);
	float caveMist = caveDepth * 0.0011 * float(CAVE_FOG);
	return (baseDensity + mist + caveMist) * float(FOG_DENSITY);
	#endif
}

vec3 noiseVolumetricIncidentColor(
	vec3 worldPosition,
	float daylight,
	float rainStrength,
	float twilight,
	out float lightStrength,
	out float anisotropy
) {
	#ifdef NETHER
	float lavaLayer = 1.0 - smoothstep(30.0, 70.0, worldPosition.y);
	lightStrength = mix(0.32, 0.68, lavaLayer);
	anisotropy = 0.14;
	return mix(vec3(0.17, 0.018, 0.007), vec3(0.62, 0.065, 0.009), lavaLayer);
	#elif defined(END)
	lightStrength = 0.46;
	anisotropy = 0.48;
	return vec3(0.24, 0.20, 0.72);
	#else
	float nightFactor = noiseNight(daylight);
	lightStrength = mix(0.16, 0.78, daylight) * mix(1.0, 0.68, rainStrength);
	anisotropy = mix(0.42, float(VOLUMETRIC_ANISOTROPY), daylight);
	vec3 moonScatter = vec3(0.20, 0.30, 0.56);
	vec3 noonScatter = vec3(1.00, 0.80, 0.52);
	vec3 twilightScatter = vec3(1.00, 0.58, 0.30);
	vec3 clearSun = mix(noonScatter, twilightScatter, twilight * 0.68);
	vec3 sunScatter = mix(clearSun, vec3(0.72, 0.76, 0.82), rainStrength);
	return mix(moonScatter, sunScatter, daylight) * mix(0.74, 1.0, 1.0 - nightFactor);
	#endif
}

vec3 noiseVolumetricShadowClip(
	sampler2D shadowMapAll,
	sampler2D shadowMapOpaque,
	sampler2D shadowColorMap,
	vec4 shadowClip,
	vec2 screenPosition,
	float texelSize,
	int sampleIndex,
	int frameIndex
) {
	#if NOISE_HAS_DIRECTIONAL_SHADOWS == 0
	return vec3(1.0);
	#else
	if (shadowClip.w <= 1e-6) return vec3(1.0);
	vec3 shadowNdc = shadowClip.xyz / shadowClip.w;
	shadowNdc.xy = noiseWarpShadowPosition(shadowNdc.xy);
	shadowNdc.z *= NOISE_SHADOW_DEPTH_SCALE;
	vec3 shadowPosition = shadowNdc * 0.5 + 0.5;
	if (shadowPosition.z <= 0.0 || shadowPosition.z >= 1.0 ||
		any(lessThanEqual(shadowPosition.xy, vec2(0.0))) ||
		any(greaterThanEqual(shadowPosition.xy, vec2(1.0)))) {
		return vec3(1.0);
	}

	float temporalShift = float(frameIndex & 7) * 0.61803398875;
	float randomValue = noiseHash(floor(screenPosition) + vec2(
		float(sampleIndex) * 17.17 + temporalShift,
		float(sampleIndex) * 9.31));
	float randomAngle = randomValue * 6.28318530718;
	vec2 stochasticOffset = vec2(cos(randomAngle), sin(randomAngle)) *
		texelSize * mix(0.25, 1.10, randomValue);
	float receiverDepth = shadowPosition.z - 0.000055;
	vec3 shadowTrans = noiseShadowTransmission(shadowMapAll, shadowMapOpaque,
		shadowColorMap, shadowPosition.xy + stochasticOffset, receiverDepth);
	float mapEdge = min(min(shadowPosition.x, 1.0 - shadowPosition.x),
		min(shadowPosition.y, 1.0 - shadowPosition.y));
	return mix(vec3(1.0), shadowTrans, smoothstep(0.005, 0.045, mapEdge));
	#endif
}

float noiseVolumetricCloudTransmission(
	vec3 worldPosition,
	vec3 sunDirectionWorld,
	float daylight,
	float rainStrength,
	float frameTimeCounter
) {
	#if defined(NETHER) || defined(END) || CLOUD_QUALITY == 0 || VOLUMETRICS < 3
	return 1.0;
	#else
	if (daylight <= 0.025 || sunDirectionWorld.y <= 0.025 ||
		worldPosition.y >= noiseCloudTop) return 1.0;
	float cloudProbeHeight = mix(noiseCloudBottom, noiseCloudTop, 0.46);
	float distanceToCloud = (cloudProbeHeight - worldPosition.y) / sunDirectionWorld.y;
	if (distanceToCloud <= 0.0 || distanceToCloud > 1800.0) return 1.0;
	vec3 cloudProbePosition = worldPosition + sunDirectionWorld * distanceToCloud;
	vec2 cloudWind = frameTimeCounter * vec2(0.00550, 0.00180);
	float cloudDensity = noiseCloudDensityLod(cloudProbePosition, cloudWind,
		rainStrength, 0.0);
	return exp(-cloudDensity * mix(1.65, 2.65, rainStrength));
	#endif
}

#if !defined NETHER && !defined END && VOXEL_VOLUMETRICS == 1 && VOXEL_LIGHTING > 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
uniform ivec2 eyeBrightnessSmooth;
uniform int isEyeInWater;
#endif

// Returns vec4(accumulatedScattering.rgb, transmittance).
vec4 noiseIntegrateVolumetricLight2(
	vec3 viewRayEnd,
	vec3 cameraWorldPosition,
	mat4 viewToPlayer,
	mat4 modelView,
	sampler2D shadowMapAll,
	sampler2D shadowMapOpaque,
	sampler2D shadowColorMap,
	sampler3D voxelLightTex,
	mat4 lightProjection,
	mat4 lightModelView,
	vec3 viewSunPosition,
	vec3 viewShadowLightPosition,
	float maximumViewDistance,
	float daylight,
	float rainStrength,
	float frameTimeCounter,
	int frameIndex,
	vec2 screenPosition,
	out vec3 voxelOnlyScattering
) {
	voxelOnlyScattering = vec3(0.0);
	#if VOLUMETRICS == 2
	const int volSteps = 16;
	const float volRange = 180.0;
	#elif VOLUMETRICS == 3
	const int volSteps = 24;
	const float volRange = 220.0;
	#else
	const int volSteps = 32;
	const float volRange = 256.0;
	#endif

	float rayLength = min(max(length(viewRayEnd) - 0.12, 0.0),
		min(maximumViewDistance, volRange));
	if (rayLength <= 0.05) return vec4(0.0, 0.0, 0.0, 1.0);

	vec3 viewDirection = noiseSafeNormalize(viewRayEnd, vec3(0.0, 0.0, -1.0));
	vec3 playerDirection = noiseSafeNormalize(mat3(viewToPlayer) * viewDirection,
		vec3(0.0, 0.0, -1.0));
	vec3 viewLightDirection = noiseSafeNormalize(
		mix(viewShadowLightPosition, viewSunPosition, daylight),
		vec3(0.0, 1.0, 0.0));
	vec3 sunDirectionWorld = noiseSafeNormalize(mat3(viewToPlayer) *
		viewSunPosition, vec3(0.0, 1.0, 0.0));
	vec3 worldUp = noiseSafeNormalize(modelView[1].xyz, vec3(0.0, 1.0, 0.0));
	float sunHeight = dot(noiseSafeNormalize(viewSunPosition, vec3(0.0, 1.0, 0.0)), worldUp);
	float twilight = (1.0 - smoothstep(0.02, 0.28, abs(sunHeight))) * (1.0 - daylight * 0.35);

	float cosineTheta = clamp(dot(-viewDirection, viewLightDirection), -1.0, 1.0);
	// Adaptive step count: short indoor/cave rays need fewer steps while keeping
	// equal or tighter world-space step spacing.
	int effectiveSteps = clamp(int(ceil(float(volSteps) * clamp(rayLength / 72.0, 0.375, 1.0))), 6, volSteps);
	float stepLength = rayLength / float(effectiveSteps);
	float temporalOffset = float(frameIndex & 15) * 0.61803398875;
	float rayJitter = fract(noiseHash(floor(screenPosition) * 0.754877666 +
		vec2(0.137, 0.719)) + temporalOffset);

	vec3 accumulatedScattering = vec3(0.0);
	float transmittance = 1.0;
	float cachedCloudTransmission = 1.0;
	int cloudTransmissionSample = -2;
	ivec2 shadowMapDimensions = textureSize(shadowMapAll, 0);
	float shadowTexelSize = 1.0 / float(max(min(shadowMapDimensions.x, shadowMapDimensions.y), 1));
	// Precompute linear shadow-clip ray instead of 4x4 matrix multiply per step.
	mat4 shadowViewProj = lightProjection * lightModelView;
	vec4 shadowClipOrigin = shadowViewProj * vec4(0.0, 0.0, 0.0, 1.0);
	vec4 shadowClipStep = shadowViewProj * vec4(playerDirection, 0.0);

	#ifndef NETHER
	float lightStrength;
	float anisotropy;
	vec3 incidentColor = noiseVolumetricIncidentColor(cameraWorldPosition,
		daylight, rainStrength, twilight, lightStrength, anisotropy);
	float phase = noiseVolumetricPhase(cosineTheta, anisotropy);
	#endif
	#if !defined NETHER && !defined END && VOXEL_VOLUMETRICS == 1 && VOXEL_LIGHTING > 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
	// Iris stores sky light in the second coordinate on a 0..240 scale.
	// Keep open ravines, above-ground interiors and submerged views unchanged.
	float caveAir = isEyeInWater == 0 ? (1.0 - smoothstep(16.0, 144.0, float(eyeBrightnessSmooth.y)))
		* (1.0 - smoothstep(42.0, 62.0, cameraWorldPosition.y)) : 0.0;
	#endif
	for (int sampleIndex = 0; sampleIndex < effectiveSteps; ++sampleIndex) {
		float sampleDistance = (float(sampleIndex) + rayJitter) * stepLength;
		vec3 playerPosition = playerDirection * sampleDistance;
		vec3 worldPosition = playerPosition + cameraWorldPosition;
		float density = noiseVolumetricDensity(worldPosition, daylight,
			rainStrength, frameTimeCounter);
		if (density <= 1e-6) continue;

		#ifdef NETHER
		float lightStrength;
		float anisotropy;
		vec3 incidentColor = noiseVolumetricIncidentColor(worldPosition,
			daylight, rainStrength, twilight, lightStrength, anisotropy);
		float phase = noiseVolumetricPhase(cosineTheta, anisotropy);
		#endif
		vec3 shadowTransmission = noiseVolumetricShadowClip(shadowMapAll,
			shadowMapOpaque, shadowColorMap,
			shadowClipOrigin + shadowClipStep * sampleDistance,
			screenPosition, shadowTexelSize, sampleIndex, frameIndex);

		if (sampleIndex - cloudTransmissionSample >= 2) {
			cachedCloudTransmission = noiseVolumetricCloudTransmission(worldPosition,
				sunDirectionWorld, daylight, rainStrength, frameTimeCounter);
			cloudTransmissionSample = sampleIndex;
		}

		float stepTransmittance = exp(-density * stepLength);
		float scatteredFraction = 1.0 - stepTransmittance;
		vec3 sampleLighting = incidentColor * shadowTransmission *
			cachedCloudTransmission * lightStrength * (0.10 + phase * 0.90) * float(LIGHT_SCATTERING);
		accumulatedScattering += transmittance * scatteredFraction * sampleLighting;

		#if VOXEL_VOLUMETRICS == 1 && VOXEL_LIGHTING > 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
		if (max(max(abs(playerPosition.x), abs(playerPosition.y)), abs(playerPosition.z)) < 32.0) {
			float voxMask = noiseVoxelGridMask(playerPosition, cameraWorldPosition);
			if (voxMask > 0.001) {
				vec3 voxUvw = clamp(noiseVoxelWorldToUvw(worldPosition, cameraWorldPosition),
					vec3(0.5 / NOISE_VOXEL_SIZE_F), vec3(1.0 - 0.5 / NOISE_VOXEL_SIZE_F));
				vec3 voxLight = max(textureLod(voxelLightTex, voxUvw, 0.0).rgb, vec3(0.0));
				float voxScatterCoeff = (density * 12.0 + 0.008) * stepLength *
					voxMask * float(LIGHT_SCATTERING) * float(VOXEL_LIGHT_STRENGTH);
				#if !defined NETHER && !defined END
				// Weak LPV tails accumulate along an entire tunnel. Thin only this
				// in-scattering, retaining a soft pocket around strong local sources.
				// One gain for all channels preserves the hue of sea lanterns.
				float peakLight = max(voxLight.r, max(voxLight.g, voxLight.b));
				float localHalo = smoothstep(0.52, 1.24, peakLight);
				float deepAir = caveAir * (1.0 - smoothstep(42.0, 62.0, worldPosition.y));
				voxScatterCoeff *= mix(1.0, mix(0.06, 0.72, localHalo), deepAir);
				#endif
				vec3 voxContribution = transmittance * voxLight * voxScatterCoeff;
				accumulatedScattering += voxContribution;
				voxelOnlyScattering += voxContribution;
			}
		}
		#endif

		transmittance *= stepTransmittance;
		if (transmittance < 0.02) break;
	}

	return vec4(min(max(accumulatedScattering, vec3(0.0)), vec3(4.0)), clamp(transmittance, 0.0, 1.0));
}

#endif