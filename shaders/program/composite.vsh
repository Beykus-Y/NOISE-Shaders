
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
uniform sampler2D colortex5;
uniform sampler2D colortex4;

void main() {
	gl_Position = ftransform();
	texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
	noiseTransformPostPosition(gl_Position, texcoord, vec2(viewWidth, viewHeight));

	float daylight = noiseDaylight(sunPosition, gbufferModelView);
	#if EYE_ADAPTATION == 1
	float meteredLuminance = noiseMeterSceneLuminance(colortex5,
		vec2(viewWidth, viewHeight));
	float targetExposure = noiseTargetExposure(meteredLuminance, daylight,
		rainStrength, isEyeInWater);
	float storedExposure = noiseDecodeExposureHistory(
		texelFetch(colortex4, ivec2(0, 0), 0).r);
	float historyMarker = texelFetch(colortex4, ivec2(1, 0), 0).r;
	float previousExposure = noiseExposureHistoryValid(historyMarker, frameCounter)
		? storedExposure : targetExposure;
	sceneExposure = noiseAdaptExposure(previousExposure, targetExposure, frameTime);
	#else
	sceneExposure = noiseTargetExposure(1.0, daylight, rainStrength, isEyeInWater);
	#endif
}
