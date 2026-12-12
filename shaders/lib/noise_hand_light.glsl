// NOISE Dynamic Hand Lighting 2.0 — Independent main-hand & off-hand
// world-space point lights with normal incidence, optional screen-space
// occlusion shadows, and volumetric air scattering.
#ifndef NOISE_HAND_LIGHT_GLSL
#define NOISE_HAND_LIGHT_GLSL

#include "/lib/noise_common.glsl"
#include "/lib/noise_options.glsl"
#include "/lib/noise_render_scale.glsl"
#include "/lib/noise_voxel_lights.glsl"

vec3 noiseHandItemRadiance(int itemId) {
	vec3 voxCol = noiseVoxelLightEmission(itemId);
	if (dot(voxCol, vec3(1.0)) > 0.001) return voxCol;
	// Fallback for unmapped modded light-emitting items.
	return vec3(1.00, 0.56, 0.22) * 1.15;
}

vec3 noiseHandLightOrigin(
	vec3 relativeEyePos,
	mat4 modelViewInv,
	float handSign
) {
	// Keep the light anchored to the player's torso in world space, independent
	// of camera pitch/zoom in 3rd-person views.
	vec3 rightXZ = noiseSafeNormalize(vec3(modelViewInv[0].x, 0.0, modelViewInv[0].z), vec3(1.0, 0.0, 0.0));
	return -relativeEyePos + vec3(0.0, -0.45, 0.0) + rightXZ * (0.20 * handSign);
}

float noiseTraceHandShadow(
	sampler2D depthTex,
	mat4 projMatrix,
	mat4 projInv,
	mat4 modelView,
	vec3 surfaceViewPos,
	vec3 handViewPos,
	vec2 fullSize,
	vec2 renderScale
) {
	#if HAND_LIGHT_SHADOWS == 0 || HAND_LIGHT < 2
	return 1.0;
	#else
	vec3 toHand = handViewPos - surfaceViewPos;
	float dist = length(toHand);
	if (dist < 0.85 || dist > float(HAND_LIGHT_RANGE)) return 1.0;

	vec3 rayDir = toHand / dist;
	// Stop short of the player's own 3rd-person body (0.75m) so the player
	// mesh does not cast jagged angular self-shadows onto the ground.
	float maxTrace = min(dist - 0.75, 5.0);
	if (maxTrace <= 0.20) return 1.0;

	vec3 rayStart = surfaceViewPos + rayDir * 0.12;
	vec3 rayEnd = rayStart + rayDir * maxTrace;
	if (rayEnd.z > -0.05) {
		float tNear = (-0.05 - rayStart.z) / max(rayDir.z, 1e-4);
		if (tNear <= 0.05) return 1.0;
		rayEnd = rayStart + rayDir * min(maxTrace, tNear);
	}

	vec4 clip0 = projMatrix * vec4(rayStart, 1.0);
	vec4 clip1 = projMatrix * vec4(rayEnd, 1.0);
	vec2 pixelSize = 1.0 / fullSize;
	vec2 minUv = pixelSize * 0.5;
	vec2 maxUv = renderScale - pixelSize * 0.5;
	float ign = fract(52.9829189 * fract(dot(floor(gl_FragCoord.xy), vec2(0.06711056, 0.00583715))));

	const int steps = 10;
	for (int i = 0; i < steps; ++i) {
		float f = (float(i) + 0.35 + 0.65 * ign) / float(steps);
		vec4 clip = mix(clip0, clip1, f);
		if (clip.w <= 1e-5) break;
		vec2 logUv = (clip.xy / clip.w) * 0.5 + 0.5;
		if (any(lessThan(logUv, vec2(0.005))) || any(greaterThan(logUv, vec2(0.995)))) break;
		vec2 physUv = clamp(logUv * renderScale, minUv, maxUv);
		float sampleDepth = textureLod(depthTex, physUv, 0.0).r;
		if (sampleDepth >= 0.9999) continue;

		float zNdc = sampleDepth * 2.0 - 1.0;
		float vz = projInv[2].z * zNdc + projInv[3].z;
		float vw = projInv[2].w * zNdc + projInv[3].w;
		float hitZ = abs(vz / (abs(vw) > 1e-6 ? vw : 1e-6));
		float rayZ = -mix(rayStart.z, rayEnd.z, f);
		float diff = rayZ - hitZ;
		if (diff > 0.06 && diff < 0.75) {
			return 0.55;
		}
	}
	return 1.0;
	#endif
}

vec3 noiseEvaluateSingleHandLight(
	vec3 playerPos,
	vec3 worldNormal,
	vec3 handOrigin,
	int lightValue,
	int itemId,
	float shadowFactor
) {
	float strength = clamp(float(lightValue) / 15.0, 0.0, 1.0);
	if (strength <= 0.0) return vec3(0.0);

	vec3 toHand = handOrigin - playerPos;
	float distSq = dot(toHand, toHand);
	float dist = sqrt(max(distSq, 1e-6));
	float maxRange = float(HAND_LIGHT_RANGE) * mix(0.45, 1.0, strength);
	if (dist >= maxRange) return vec3(0.0);

	vec3 toHandDir = toHand / dist;
	float ndotl = mix(0.42, 1.0, max(dot(worldNormal, toHandDir), 0.0));
	float distAtten = 1.0 / (1.0 + distSq * 0.095);
	float rangeFade = 1.0 - smoothstep(maxRange * 0.55, maxRange, dist);
	vec3 radiance = noiseHandItemRadiance(itemId);

	return radiance * (strength * distAtten * rangeFade * ndotl * shadowFactor * 0.92 * float(HAND_LIGHT_STRENGTH));
}

vec3 noiseEvaluateHandLighting2(
	vec3 playerPos,
	vec3 worldNormal,
	vec3 viewPos,
	vec3 relativeEyePos,
	mat4 modelView,
	mat4 modelViewInv,
	mat4 projMatrix,
	mat4 projInv,
	sampler2D depthTex,
	vec2 fullSize,
	vec2 renderScale,
	int mainLightValue,
	int mainItemId,
	int offLightValue,
	int offItemId
) {
	#if HAND_LIGHT == 0
	return vec3(0.0);
	#else
	if (mainLightValue <= 0 && offLightValue <= 0) return vec3(0.0);

	vec3 fromTorso = playerPos + relativeEyePos + vec3(0.0, 0.45, 0.0);
	float reach = float(HAND_LIGHT_RANGE) + 0.21;
	if (dot(fromTorso, fromTorso) > reach * reach) return vec3(0.0);
	vec3 totalHandLight = vec3(0.0);
	if (mainLightValue > 0) {
		vec3 mainOrigin = noiseHandLightOrigin(relativeEyePos, modelViewInv, 1.0);
		vec3 mainViewPos = (modelView * vec4(mainOrigin, 1.0)).xyz;
		float mainShadow = noiseTraceHandShadow(depthTex, projMatrix, projInv,
			modelView, viewPos, mainViewPos, fullSize, renderScale);
		totalHandLight += noiseEvaluateSingleHandLight(playerPos, worldNormal,
			mainOrigin, mainLightValue, mainItemId, mainShadow);
	}
	if (offLightValue > 0) {
		vec3 offOrigin = noiseHandLightOrigin(relativeEyePos, modelViewInv, -1.0);
		vec3 offViewPos = (modelView * vec4(offOrigin, 1.0)).xyz;
		float offShadow = noiseTraceHandShadow(depthTex, projMatrix, projInv,
			modelView, viewPos, offViewPos, fullSize, renderScale);
		totalHandLight += noiseEvaluateSingleHandLight(playerPos, worldNormal,
			offOrigin, offLightValue, offItemId, offShadow);
	}
	return totalHandLight;
	#endif
}

#endif