// Screen-Space Global Illumination (SSGI) helpers for NOISE Shaders.
// Uses clip-space ray interpolation, cosine-weighted hemisphere sampling,
// normal-aware backface rejection, and bilateral depth/normal filtering.
#ifndef NOISE_SSGI_GLSL
#define NOISE_SSGI_GLSL

#include "/lib/noise_common.glsl"
#include "/lib/noise_options.glsl"
#include "/lib/noise_render_scale.glsl"

float noiseSsgiLinearDepth(mat4 projInv, float ndcDepth01) {
	float zNdc = ndcDepth01 * 2.0 - 1.0;
	float viewZ = projInv[2].z * zNdc + projInv[3].z;
	float viewW = projInv[2].w * zNdc + projInv[3].w;
	float safeW = abs(viewW) > 1e-6 ? viewW : (viewW < 0.0 ? -1e-6 : 1e-6);
	return abs(viewZ / safeW);
}

vec3 noiseSsgiReconstructViewPos(mat4 projInv, vec2 logicalUv, float ndcDepth01) {
	vec4 clip = vec4(logicalUv * 2.0 - 1.0, ndcDepth01 * 2.0 - 1.0, 1.0);
	vec4 viewPos = projInv * clip;
	float safeW = abs(viewPos.w) > 1e-6 ? viewPos.w : (viewPos.w < 0.0 ? -1e-6 : 1e-6);
	return viewPos.xyz / safeW;
}

void noiseSsgiOrthonormalBasis(vec3 n, out vec3 tangent, out vec3 bitangent) {
	vec3 up = abs(n.z) < 0.999 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
	tangent = normalize(cross(up, n));
	bitangent = cross(n, tangent);
}

vec3 noiseSsgiSampleHemisphere(vec2 pixelCoord, int rayIndex, int rayCount, int frameIndex) {
	float ign = fract(52.9829189 * fract(dot(floor(pixelCoord), vec2(0.06711056, 0.00583715))));
	float temporalPhase = float(frameIndex & 15) * 0.61803398875;
	float u1 = fract(ign + (float(rayIndex) + 0.5) / float(rayCount) + temporalPhase);
	float u2 = fract(noiseHash(floor(pixelCoord) + vec2(float(rayIndex) * 13.37, float(frameIndex & 15) * 7.13)) + 0.381966);
	float phi = u1 * 6.28318530718;
	float cosTheta = sqrt(max(1.0 - u2, 0.0));
	float sinTheta = sqrt(max(u2, 0.0));
	return vec3(cos(phi) * sinTheta, sin(phi) * sinTheta, cosTheta);
}

// Returns vec4(indirectRadiance.rgb, rayHitRate).
vec4 noiseTraceSsgi(
	sampler2D sceneColorTex,
	sampler2D worldNormalTex,
	sampler2D depthTex,
	mat4 projMatrix,
	mat4 projInv,
	mat4 modelView,
	vec2 logicalUv,
	vec2 pixelCoord,
	vec2 fullSize,
	vec2 renderScale,
	int frameIndex
) {
	#if SSGI == 0
	return vec4(0.0);
	#else
	vec2 pixelSize = 1.0 / fullSize;
	vec2 minUv = pixelSize * 0.5;
	vec2 maxUv = renderScale - pixelSize * 0.5;
	vec2 physicalUv = clamp(logicalUv * renderScale, minUv, maxUv);

	float centerDepth = textureLod(depthTex, physicalUv, 0.0).r;
	if (centerDepth >= 0.9999) return vec4(0.0);

	vec4 normalSample = textureLod(worldNormalTex, physicalUv, 0.0);
	if (normalSample.a < 0.5) return vec4(0.0);

	vec3 worldNormal = noiseSafeNormalize(normalSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0));
	vec3 viewNormal = noiseSafeNormalize(mat3(modelView) * worldNormal, vec3(0.0, 1.0, 0.0));
	vec3 viewPos = noiseSsgiReconstructViewPos(projInv, logicalUv, centerDepth);
	float linearDepth = max(-viewPos.z, 0.05);

	if (linearDepth > 96.0) return vec4(0.0);
	float distanceFade = 1.0 - smoothstep(64.0, 96.0, linearDepth);

	vec3 tangent, bitangent;
	noiseSsgiOrthonormalBasis(viewNormal, tangent, bitangent);

	#if SSGI == 1
	const int rayCount = 2;
	const int stepCount = 8;
	const float maxRange = 14.0;
	#elif SSGI == 2
	const int rayCount = 3;
	const int stepCount = 10;
	const float maxRange = 18.0;
	#else
	const int rayCount = 4;
	const int stepCount = 14;
	const float maxRange = 26.0;
	#endif

	vec3 rayOrigin = viewPos + viewNormal * (0.045 + linearDepth * 0.0025);
	vec4 clip0 = projMatrix * vec4(rayOrigin, 1.0);
	float stepJitter = fract(52.9829189 * fract(dot(floor(pixelCoord) + vec2(float(frameIndex & 7) * 3.0),
		vec2(0.06711056, 0.00583715))));

	vec3 indirectLight = vec3(0.0);
	float hitCount = 0.0;
	for (int r = 0; r < rayCount; ++r) {
		vec3 localDir = noiseSsgiSampleHemisphere(pixelCoord, r, rayCount, frameIndex);
		vec3 rayDir = normalize(tangent * localDir.x + bitangent * localDir.y + viewNormal * localDir.z);

		float tMax = maxRange;
		if (rayDir.z > 0.0) {
			float tNear = (-0.05 - rayOrigin.z) / rayDir.z;
			if (tNear <= 0.02) continue;
			tMax = min(tMax, tNear);
		}
		vec3 rayEnd = rayOrigin + rayDir * tMax;
		vec4 clip1 = projMatrix * vec4(rayEnd, 1.0);

		float prevT = 0.0;
		for (int s = 0; s < stepCount; ++s) {
			float fracS = (float(s) + 0.30 + 0.70 * fract(stepJitter + float(r) * 0.33)) / float(stepCount);
			float travelFrac = pow(fracS, 1.40);
			float travel = travelFrac * tMax;
			float stepLen = travel - prevT;
			prevT = travel;

			vec4 clip = mix(clip0, clip1, travelFrac);
			if (clip.w <= 1e-5) break;
			vec2 sampleLogicalUv = (clip.xy / clip.w) * 0.5 + 0.5;
			if (any(lessThanEqual(sampleLogicalUv, vec2(0.005))) ||
				any(greaterThanEqual(sampleLogicalUv, vec2(0.995)))) {
				break;
			}

			vec2 samplePhysicalUv = clamp(sampleLogicalUv * renderScale, minUv, maxUv);
			float hitDepth = textureLod(depthTex, samplePhysicalUv, 0.0).r;
			if (hitDepth >= 0.9999) continue;

			float hitLinearZ = noiseSsgiLinearDepth(projInv, hitDepth);
			float rayDepth = -mix(rayOrigin.z, rayEnd.z, travelFrac);
			float depthDiff = rayDepth - hitLinearZ;
			float thickness = 0.22 + stepLen * 1.35 + travel * 0.035;

			if (depthDiff > 0.0 && depthDiff < thickness) {
				vec4 hitNormSample = textureLod(worldNormalTex, samplePhysicalUv, 0.0);
				if (hitNormSample.a > 0.5) {
					vec3 hitWorldNormal = noiseSafeNormalize(hitNormSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0));
					vec3 hitViewNormal = noiseSafeNormalize(mat3(modelView) * hitWorldNormal, vec3(0.0, 1.0, 0.0));
					if (dot(hitViewNormal, rayDir) > 0.35) {
						continue;
					}
				}

				vec3 hitRadiance = textureLod(sceneColorTex, samplePhysicalUv, 0.0).rgb;
				hitRadiance = min(max(hitRadiance, vec3(0.0)), vec3(6.0));
				float edgeDist = min(min(sampleLogicalUv.x, 1.0 - sampleLogicalUv.x),
					min(sampleLogicalUv.y, 1.0 - sampleLogicalUv.y));
				float edgeFade = smoothstep(0.01, 0.08, edgeDist);
				float rangeFade = 1.0 - smoothstep(maxRange * 0.65, maxRange, travel);
				indirectLight += hitRadiance * (edgeFade * rangeFade);
				hitCount += 1.0;
				break;
			}
		}
	}

	return vec4((indirectLight / float(rayCount)) * distanceFade, hitCount / float(rayCount));
	#endif
}

#endif