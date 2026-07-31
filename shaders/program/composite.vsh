
#include "/lib/noise_render_scale.glsl"
#include "/lib/noise_exposure.glsl"

out vec2 texcoord;
flat out float sceneExposure;
uniform float viewWidth, viewHeight;
uniform float frameTime;
uniform float rainStrength;
uniform int frameCounter;
uniform int isEyeInWater;
uniform vec3 sunPosition;
uniform mat4 gbufferModelView;
uniform sampler2D depthtex1;
uniform sampler2D colortex3;
uniform sampler2D colortex5;
uniform sampler2D colortex4;

float noiseSceneSkyVisibility(vec2 viewSize) {
	vec2 renderScale = noiseRenderScale2(max(viewSize, vec2(1.0)));
	float visibleSky = 0.0;
	float totalWeight = 0.0;
	for (int sampleY = 0; sampleY < 3; ++sampleY) {
		for (int sampleX = 0; sampleX < 5; ++sampleX) {
			vec2 logicalUv = (vec2(sampleX, sampleY) + 0.5) / vec2(5.0, 3.0);
			vec2 physicalUv = logicalUv * renderScale;
			float sampleDepth = textureLod(depthtex1, physicalUv, 0.0).r;
			float sampleSkylight = sampleDepth >= 0.9999 ? 1.0
				: textureLod(colortex3, physicalUv, 0.0).g;
			float centreWeight = mix(1.0, 0.72,
				smoothstep(0.18, 0.70, length(logicalUv - 0.5)));
			visibleSky += smoothstep(0.14, 0.82, sampleSkylight) * centreWeight;
			totalWeight += centreWeight;
		}
	}
	return clamp(visibleSky / max(totalWeight, 1e-4), 0.0, 1.0);
}

void main() {
	gl_Position = ftransform();
	texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
	noiseTransformPostPosition(gl_Position, texcoord, vec2(viewWidth, viewHeight));

	float daylight = noiseDaylight(sunPosition, gbufferModelView);
	float sceneSkyVisibility = noiseSceneSkyVisibility(vec2(viewWidth, viewHeight));
	#if EYE_ADAPTATION == 1
	float meteredLuminance = noiseMeterSceneLuminance(colortex5,
		vec2(viewWidth, viewHeight));
	float targetExposure = noiseTargetExposure(meteredLuminance, daylight,
		rainStrength, isEyeInWater, sceneSkyVisibility);
	float storedExposure = noiseDecodeExposureHistory(
		texelFetch(colortex4, ivec2(0, 0), 0).r);
	float historyMarker = texelFetch(colortex4, ivec2(1, 0), 0).r;
	float previousExposure = noiseExposureHistoryValid(historyMarker, frameCounter)
		? storedExposure : targetExposure;
	sceneExposure = noiseAdaptExposure(previousExposure, targetExposure, frameTime);
	#else
	sceneExposure = noiseTargetExposure(1.0, daylight, rainStrength,
		isEyeInWater, sceneSkyVisibility);
	#endif
}
