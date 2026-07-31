
uniform sampler2D colortex0;
uniform float viewWidth;
uniform float viewHeight;

in vec2 texcoord;

#include "/lib/noise_antialiasing.glsl"

layout(location = 0) out vec4 finalOutput;

void main() {
	ivec2 imageSizeValue = ivec2(viewWidth, viewHeight);
	ivec2 pixel = clamp(ivec2(gl_FragCoord.xy), ivec2(0), imageSizeValue - 1);
	#if AA_MODE == 1 && UPSCALE_MODE == 1 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
		// EASU reconstructs first; FXAA then sees the final display-resolution
		// edges instead of blurring the reduced source before upscaling.
		vec3 finalColor = noiseFxaaFullResolution(colortex0, texcoord,
			1.0 / vec2(viewWidth, viewHeight));
	#elif UPSCALE_MODE == 1 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
		vec3 finalColor = noiseRcas(colortex0, pixel, imageSizeValue, float(FSR_SHARPNESS));
	#else
		vec3 finalColor = texelFetch(colortex0, pixel, 0).rgb;
	#endif
	finalOutput = vec4(clamp(finalColor, 0.0, 1.0), 1.0);
}
