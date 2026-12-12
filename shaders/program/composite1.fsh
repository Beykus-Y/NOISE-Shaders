
uniform sampler2D colortex0;
uniform sampler2D colortex3;
uniform sampler2D colortex4;
uniform sampler2D colortex6;
uniform sampler2D depthtex0;
uniform sampler2D depthtex1;
uniform sampler2D depthtex2;

uniform float viewWidth;
uniform float viewHeight;
uniform int frameCounter;
uniform vec3 cameraPosition;
uniform vec3 previousCameraPosition;
uniform mat4 gbufferProjection;
uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferPreviousProjection;
uniform mat4 gbufferPreviousModelView;

in vec2 texcoord;

#include "/lib/noise_antialiasing.glsl"
#include "/lib/noise_temporal.glsl"

/* RENDERTARGETS: 7 */
layout(location = 0) out vec4 aaResult;


vec4 noiseTemporalResolve(vec2 physicalUv, float currentDepth, vec3 currentColor) {
	vec2 viewSize = vec2(viewWidth, viewHeight);
	vec2 pixelSize = 1.0 / viewSize;
	vec2 scale = noiseRenderScale2(viewSize);
	vec2 logicalUv = noiseLogicalUv(physicalUv, viewSize);

	// Projection jitter changes the sub-pixel sample taken by rasterization, but
	// the temporal result itself lives on a fixed logical pixel grid. Applying
	// jitter again during reconstruction makes history coordinates oscillate.
	float preHandDepth = texture(depthtex2, physicalUv).r;
	float handMaskAlpha = texture(colortex3, physicalUv).a;
	if (currentDepth + 1e-6 < preHandDepth || handMaskAlpha < 0.5) {
		return vec4(currentColor, noiseTemporalEncodeSamples(1.0));
	}
	bool skyPixel = currentDepth >= 0.999999;
	vec4 previousClip;
	if (skyPixel) {
		// Sky depth has no finite position. Reproject its world-space direction so
		// camera translation cannot drag the infinitely distant atmosphere.
		vec4 viewFar = gbufferProjectionInverse *
			vec4(logicalUv * 2.0 - 1.0, 1.0, 1.0);
		float farW = abs(viewFar.w) > 1e-6
			? viewFar.w : (viewFar.w < 0.0 ? -1e-6 : 1e-6);
		vec3 currentViewDirection = normalize(viewFar.xyz / farW);
		vec3 worldDirection = normalize(mat3(gbufferModelViewInverse) *
			currentViewDirection);
		// Clouds occupy a finite layer. Reproject through its representative
		// midpoint when the view ray reaches it; otherwise keep pure direction.
		float cloudPlaneDistance = (400.0 - cameraPosition.y) /
			max(worldDirection.y, 1e-5);
		if (worldDirection.y > 0.004 && cloudPlaneDistance > 0.0 &&
			cloudPlaneDistance < 2100.0) {
			vec3 cloudWorldPosition = cameraPosition +
				worldDirection * cloudPlaneDistance;
			vec3 previousCloudPlayerPosition = cloudWorldPosition -
				previousCameraPosition;
			vec4 previousCloudView = gbufferPreviousModelView *
				vec4(previousCloudPlayerPosition, 1.0);
			previousClip = gbufferPreviousProjection * previousCloudView;
		} else {
			vec3 previousViewDirection = mat3(gbufferPreviousModelView) *
				worldDirection;
			previousClip = gbufferPreviousProjection *
				vec4(previousViewDirection, 0.0);
		}
	} else {
		vec4 viewPosition = gbufferProjectionInverse *
			vec4(logicalUv * 2.0 - 1.0,
			currentDepth * 2.0 - 1.0, 1.0);
		float safeViewW = abs(viewPosition.w) > 1e-6
			? viewPosition.w : (viewPosition.w < 0.0 ? -1e-6 : 1e-6);
		viewPosition /= safeViewW;
		vec3 previousPlayerPosition = (gbufferModelViewInverse *
			vec4(viewPosition.xyz, 1.0)).xyz + (cameraPosition - previousCameraPosition);
		vec4 previousViewPosition = gbufferPreviousModelView *
			vec4(previousPlayerPosition, 1.0);
		previousClip = gbufferPreviousProjection * previousViewPosition;
	}

	bool validProjection = previousClip.w > 1e-5;
	vec3 previousNdc = previousClip.xyz / max(abs(previousClip.w), 1e-6);
	vec2 previousLogicalUv = previousNdc.xy * 0.5 + 0.5;
	vec2 historyUv = noisePhysicalUv(previousLogicalUv, viewSize);

	validProjection = validProjection && all(greaterThan(historyUv, pixelSize * 0.5));
	validProjection = validProjection && all(lessThan(historyUv, scale - pixelSize * 0.5));
	validProjection = validProjection && length(cameraPosition - previousCameraPosition) < 8.0;
	validProjection = validProjection && frameCounter > 1;
	float projectionDelta = length(gbufferProjection[0] - gbufferPreviousProjection[0])
		+ length(gbufferProjection[1] - gbufferPreviousProjection[1])
		+ length(gbufferProjection[2] - gbufferPreviousProjection[2]);
	validProjection = validProjection && projectionDelta < 1e-5;

	vec4 fresh = vec4(currentColor, noiseTemporalEncodeSamples(1.0));
	if (!validProjection) return fresh;
	vec4 historySample = textureLod(colortex6, historyUv, 0.0);
	if (any(isnan(historySample)) || any(isinf(historySample)) ||
     skyPixel != (historySample.a >= 0.999999)) return fresh;
	if (!skyPixel) {
		float expectedPreviousDepth = previousNdc.z * 0.5 + 0.5;
		float depthTolerance = mix(0.0040, 0.0008,
			clamp(expectedPreviousDepth, 0.0, 1.0));
		validProjection = validProjection &&
			abs(historySample.a - expectedPreviousDepth) < depthTolerance;
	}

	if (!validProjection) return fresh;
	vec3 neighborhoodMin = currentColor;
	vec3 neighborhoodMax = currentColor;
	vec3 neighborhoodAverage = vec3(0.0);
	for (int y = -1; y <= 1; ++y) {
		for (int x = -1; x <= 1; ++x) {
			vec2 sampleUv = noiseClampSourceUv(physicalUv + vec2(x, y) * pixelSize, pixelSize);
			vec3 sampleColor = textureLod(colortex0, sampleUv, 0.0).rgb;
			neighborhoodMin = min(neighborhoodMin, sampleColor);
			neighborhoodMax = max(neighborhoodMax, sampleColor);
			neighborhoodAverage += sampleColor;
		}
	}
	neighborhoodAverage *= 1.0 / 9.0;
	vec3 clampMargin = (neighborhoodMax - neighborhoodMin) * 0.08 + vec3(0.0015);
	vec3 historyColor = clamp(historySample.rgb, neighborhoodMin - clampMargin, neighborhoodMax + clampMargin);

	float motion = length(previousLogicalUv - logicalUv);
	float colorDifference = length(historyColor - currentColor) /
		max(length(neighborhoodAverage) + 0.08, 0.08);
	float motionConfidence = 1.0 - smoothstep(0.002, 0.075, motion);
	float colorConfidence = exp(-colorDifference * 3.5);
	// Stochastic soft shadows intentionally change between frames. Treating
	// that variation as a scene change capped their effective history at only a
	// few samples, regardless of TEMPORAL_FRAMES. The gbuffer penumbra mask
	// raises the confidence only for shadow integration; ordinary surfaces keep
	// the stricter color rejection used to prevent ghosting.
	float penumbraMask = texture(colortex3, physicalUv).r;
	// Static PCF no longer needs near-unconditional history acceptance. A modest
	// floor still suppresses sub-pixel shimmer without leaving a second shadow
	// silhouette behind moving geometry or a moving sun.
	colorConfidence = mix(colorConfidence, max(colorConfidence, 0.82), penumbraMask);
	float skyResponse = skyPixel ? 0.72 : 1.0;
	float opaqueDepth = texture(depthtex1, physicalUv).r;
	bool translucentPixel = currentDepth + 1e-6 < opaqueDepth;
	float responsiveSurface = translucentPixel ? 0.42 : 1.0;
	float historyConfidence = validProjection
		? motionConfidence * colorConfidence * skyResponse * responsiveSurface
		: 0.0;
	vec2 safeMetadataUv = clamp(historyUv, pixelSize * 0.5,
		scale - pixelSize * 0.5);
	ivec2 metadataSize = textureSize(colortex4, 0);
	ivec2 metadataPixel = clamp(ivec2(safeMetadataUv * vec2(metadataSize)),
		ivec2(0), metadataSize - 1);
	float previousSamples = any(notEqual(metadataPixel, ivec2(0, 0))) &&
		any(notEqual(metadataPixel, ivec2(1, 0)))
		? texelFetch(colortex4, metadataPixel, 0).r
		: noiseTemporalEncodeSamples(1.0);
	vec2 temporalState = noiseTemporalAccumulate(previousSamples, historyConfidence);
	return vec4(mix(currentColor, historyColor, temporalState.x), temporalState.y);
}

void main() {
	vec2 pixelSize = 1.0 / vec2(viewWidth, viewHeight);
	vec2 sourceUv = texcoord;
	// Do not resample the current jittered frame. Fractional filtering of depth
	// invents positions at geometry edges and makes reprojection oscillate,
	// especially at low render scales. noiseTemporalResolve removes the current
	// jitter only while reconstructing the world position.
	vec3 currentColor = texture(colortex0, sourceUv).rgb;
	float currentExposure = texture(colortex0, sourceUv).a;
	float currentDepth = texture(depthtex0, sourceUv).r;
	float encodedSampleCount = noiseTemporalEncodeSamples(1.0);

	#if AA_MODE == 1
		// EASU already performs edge-adaptive reconstruction. Blurring its
		// low-resolution input with FXAA first destroys detail that RCAS cannot
		// recover and produces a soft image with artificially sharp contours.
		// OptiFine does not expose the Iris custom-image upscale path, so LOW must
		// retain FXAA there even though its shared profile selects UPSCALE_MODE=1.
		#if UPSCALE_MODE == 0 || !(defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES)
			currentColor = noiseFxaa(colortex0, texcoord, pixelSize);
		#endif
	#elif AA_MODE == 2
		// The Iris compute path resolves temporal history once at scene
		// resolution. This remains the non-compute compatibility fallback.
		#if TEMPORAL_FRAMES > 1 && !(defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES)
			vec4 temporalResult = noiseTemporalResolve(sourceUv, currentDepth, currentColor);
			currentColor = temporalResult.rgb;
			encodedSampleCount = temporalResult.a;
		#endif
	#endif

	// Carry per-pixel temporal counts to composite2 without reading and writing
	// colortex4 in the same pass. Pixel (0,0) transports exposure separately.
	aaResult = vec4(clamp(currentColor, 0.0, 1.0), encodedSampleCount);
	if (all(equal(ivec2(gl_FragCoord.xy), ivec2(0, 0)))) {
		aaResult.a = currentExposure;
	}
}
