// NOISE Ground Truth Ambient Occlusion (GTAO) — Horizon-based analytical
// ambient occlusion in view space using G-buffer normals and linear depth.
#ifndef NOISE_GTAO_GLSL
#define NOISE_GTAO_GLSL

#include "/lib/noise_common.glsl"
#include "/lib/noise_options.glsl"
#include "/lib/noise_render_scale.glsl"
#include "/lib/noise_ssgi.glsl"

float noiseGtaoIntegrateArc(float h1, float h2, float nAngle, float sinN, float cosN) {
	float a1 = 0.25 * (-cos(2.0 * h1 - nAngle) + cosN + 2.0 * h1 * sinN);
	float a2 = 0.25 * (-cos(2.0 * h2 - nAngle) + cosN + 2.0 * h2 * sinN);
	return a1 + a2;
}

float noiseComputeGtao(
	sampler2D depthTex,
	sampler2D worldNormalTex,
	mat4 projMatrix,
	mat4 projInv,
	mat4 modelView,
	vec2 logicalUv,
	vec2 pixelCoord,
	vec2 fullSize,
	vec2 renderScale,
	int frameIndex
) {
	#if AO < 2
	return 1.0;
	#else
	vec2 pixelSize = 1.0 / fullSize;
	vec2 minUv = pixelSize * 0.5;
	vec2 maxUv = renderScale - pixelSize * 0.5;
	vec2 physicalUv = clamp(logicalUv * renderScale, minUv, maxUv);

	float centerDepth = textureLod(depthTex, physicalUv, 0.0).r;
	if (centerDepth >= 0.9999) return 1.0;

	vec4 normSample = textureLod(worldNormalTex, physicalUv, 0.0);
	if (normSample.a < 0.5) return 1.0;

	vec3 viewPos = noiseSsgiReconstructViewPos(projInv, logicalUv, centerDepth);
	float linearZ = max(-viewPos.z, 0.05);
	if (linearZ > 96.0) return 1.0;
	float distFade = 1.0 - smoothstep(64.0, 96.0, linearZ);

	vec3 worldNormal = noiseSafeNormalize(normSample.rgb * 2.0 - 1.0, vec3(0.0, 1.0, 0.0));
	vec3 viewNormal = noiseSafeNormalize(mat3(modelView) * worldNormal, vec3(0.0, 1.0, 0.0));
	vec3 viewDir = noiseSafeNormalize(-viewPos, vec3(0.0, 0.0, 1.0));

	float invHalfFovTan = 1.0 / max(abs(projInv[1][1]), 1e-4);
	float worldRadius = 1.15;
	float radiusUvY = clamp(worldRadius * invHalfFovTan * 0.5 / linearZ,
		2.5 * pixelSize.y, 28.0 * pixelSize.y);
	vec2 screenRadius = vec2(radiusUvY * (fullSize.y / max(fullSize.x, 1.0)), radiusUvY);

	float ign = fract(52.9829189 * fract(dot(floor(pixelCoord), vec2(0.06711056, 0.00583715))));
	float temporalRot = float(frameIndex & 7) * 0.39269908; // pi / 8
	float baseAngle = ign * 3.14159265 + temporalRot;
	float stepJitter = fract(ign * 7.31 + float(frameIndex & 7) * 0.61803398);

	const int sliceCount = 2;
	const int stepsPerSide = 3;
	float visibility = 0.0;

	for (int s = 0; s < sliceCount; ++s) {
		float phi = baseAngle + float(s) * 1.57079632679;
		vec2 omega = vec2(cos(phi), sin(phi));
		vec3 dirVec = vec3(omega.x, omega.y, 0.0);

		vec3 orthoDir = dirVec - dot(dirVec, viewDir) * viewDir;
		vec3 axisVec = cross(dirVec, viewDir);
		float axisLen = length(axisVec);
		vec3 sliceNormal = axisLen > 1e-5 ? (axisVec / axisLen) : vec3(0.0, 1.0, 0.0);
		vec3 projNormal = viewNormal - sliceNormal * dot(viewNormal, sliceNormal);
		float projNormalLen = length(projNormal);

		float cosN = clamp(dot(projNormal, viewDir) / max(projNormalLen, 1e-5), -1.0, 1.0);
		float signN = sign(dot(orthoDir, projNormal));
		float nAngle = signN * acos(cosN);
		float sinN = sin(nAngle);

		float maxCos1 = -1.0;
		float maxCos2 = -1.0;

		for (int t = 1; t <= stepsPerSide; ++t) {
			float fracT = (float(t) - 0.35 + 0.35 * stepJitter) / float(stepsPerSide);
			vec2 uvOffset = omega * screenRadius * fracT;

			// Positive direction
			vec2 uv1 = logicalUv + uvOffset;
			if (all(greaterThan(uv1, vec2(0.002))) && all(lessThan(uv1, vec2(0.998)))) {
				vec2 pUv1 = clamp(uv1 * renderScale, minUv, maxUv);
				float d1 = textureLod(depthTex, pUv1, 0.0).r;
				if (d1 < 0.9999) {
					vec3 sPos1 = noiseSsgiReconstructViewPos(projInv, uv1, d1);
					vec3 diff1 = sPos1 - viewPos;
					float dist1 = length(diff1);
					if (dist1 > 0.02) {
						float falloff1 = 1.0 - smoothstep(worldRadius * 0.55, worldRadius * 1.35, dist1);
						float hCos1 = dot(diff1 / dist1, viewDir);
						maxCos1 = max(maxCos1, mix(-1.0, hCos1, falloff1));
					}
				}
			}

			// Negative direction
			vec2 uv2 = logicalUv - uvOffset;
			if (all(greaterThan(uv2, vec2(0.002))) && all(lessThan(uv2, vec2(0.998)))) {
				vec2 pUv2 = clamp(uv2 * renderScale, minUv, maxUv);
				float d2 = textureLod(depthTex, pUv2, 0.0).r;
				if (d2 < 0.9999) {
					vec3 sPos2 = noiseSsgiReconstructViewPos(projInv, uv2, d2);
					vec3 diff2 = sPos2 - viewPos;
					float dist2 = length(diff2);
					if (dist2 > 0.02) {
						float falloff2 = 1.0 - smoothstep(worldRadius * 0.55, worldRadius * 1.35, dist2);
						float hCos2 = dot(diff2 / dist2, viewDir);
						maxCos2 = max(maxCos2, mix(-1.0, hCos2, falloff2));
					}
				}
			}
		}

		float h1 = nAngle + max(-acos(clamp(maxCos1, -1.0, 1.0)) - nAngle, -1.57079632679);
		float h2 = nAngle + min( acos(clamp(maxCos2, -1.0, 1.0)) - nAngle,  1.57079632679);
		visibility += projNormalLen * noiseGtaoIntegrateArc(h1, h2, nAngle, sinN, cosN);
	}

	float aoVis = clamp(visibility / float(sliceCount), 0.0, 1.0);
	return mix(1.0, aoVis, distFade);
	#endif
}

#endif