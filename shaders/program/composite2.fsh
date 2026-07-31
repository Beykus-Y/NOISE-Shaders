#if defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
#extension GL_ARB_shader_image_load_store : require
#endif

uniform sampler2D colortex7;
uniform sampler2D depthtex0;
uniform float viewWidth;
uniform float viewHeight;
#if defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
uniform sampler2D noise_fsr_sampler;
layout(r32f) writeonly uniform image2D noise_tsr_depth_img;
#endif

in vec2 texcoord;

#include "/lib/noise_antialiasing.glsl"
#include "/lib/noise_exposure.glsl"

/* RENDERTARGETS: 0,6,4 */
layout(location = 0) out vec4 sceneOutput;
layout(location = 1) out vec4 historyOutput;
layout(location = 2) out vec4 temporalMetadataOutput;

void main() {
	ivec2 outputSize = ivec2(viewWidth, viewHeight);
	ivec2 outputPixel = clamp(ivec2(gl_FragCoord.xy), ivec2(0), outputSize - 1);
	float currentExposure = texelFetch(colortex7, ivec2(0, 0), 0).a;

	#if defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
		ivec2 sourcePixel = noiseUpscaleSourcePixel(outputPixel, outputSize);

		#if UPSCALE_MODE == 1 && UPSCALE_QUALITY == 1
			vec3 resolvedColor = noiseEasu(noise_fsr_sampler, outputPixel, outputSize);
		#elif UPSCALE_MODE == 1
			vec3 resolvedColor = noiseFastUpscale(noise_fsr_sampler,
				outputPixel, outputSize, vec2(0.0));
		#else
			vec3 resolvedColor = texelFetch(noise_fsr_sampler, sourcePixel, 0).rgb;
		#endif

		float encodedSamples = texelFetch(noise_fsr_sampler, sourcePixel, 0).a;
		float resolvedDepth = texelFetch(depthtex0, sourcePixel, 0).r;
		// Keep EASU out of the recursive history. A neutral linear reconstruction
		// preserves the low-resolution temporal signal instead of sharpening it
		// again on every frame.
		#if UPSCALE_MODE == 1
			vec3 historyColor = noiseFastUpscale(noise_fsr_sampler,
				outputPixel, outputSize, vec2(0.0));
		#else
			vec3 historyColor = resolvedColor;
		#endif
		sceneOutput = vec4(resolvedColor, 1.0);
		historyOutput = vec4(historyColor, encodedSamples);
		temporalMetadataOutput = vec4(encodedSamples, 0.0, 0.0, 1.0);
	#else
		vec4 resolvedSample = texture(colortex7, texcoord);
		vec3 resolvedColor = resolvedSample.rgb;
		float resolvedDepth = texture(depthtex0, texcoord).r;
		sceneOutput = vec4(resolvedColor, 1.0);
		// The compatibility path keeps depth in history alpha and sample counts in
		// the separate R8 colortex4 target.
		historyOutput = vec4(resolvedColor, resolvedDepth);
		temporalMetadataOutput = vec4(resolvedSample.a, 0.0, 0.0, 1.0);
	#endif

	#if defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
		// Compute runs before this fragment stage, so it has already consumed the
		// previous image. Store current depth at full display resolution for the
		// next frame after low-resolution source pixels have been reconstructed.
		imageStore(noise_tsr_depth_img, outputPixel,
			vec4(resolvedDepth, 0.0, 0.0, 1.0));
	#endif

	// Reserve two R8 metadata texels for logarithmic exposure history. Fragment
	// TAA excludes them from its sample-count lookup; compute keeps counts in
	// colortex6.a instead.
	if (all(equal(outputPixel, ivec2(0, 0)))) {
		temporalMetadataOutput.r = noiseEncodeExposureHistory(currentExposure);
	} else if (all(equal(outputPixel, ivec2(1, 0)))) {
		temporalMetadataOutput.r = NOISE_EXPOSURE_HISTORY_MARKER;
	}
}
