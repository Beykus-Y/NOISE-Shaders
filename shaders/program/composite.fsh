
uniform sampler2D colortex0;
uniform sampler2D colortex3;
uniform sampler2D depthtex1;
#if defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
uniform sampler2D noise_bloom_sampler;
#endif

#include "/lib/noise_buffers.glsl"
uniform vec3 fogColor;
uniform float viewWidth;
uniform float viewHeight;
uniform float far;
uniform float rainStrength;
uniform vec3 sunPosition;
uniform mat4 gbufferModelView;
uniform mat4 gbufferProjectionInverse;
uniform int frameCounter;
uniform int isEyeInWater;

in vec2 texcoord;
flat in float sceneExposure;

#include "/lib/noise_common.glsl"
#include "/lib/noise_options.glsl"
#include "/lib/noise_exposure.glsl"
#include "/lib/dimensions/noise_nether.glsl"
#include "/lib/dimensions/noise_end.glsl"
#include "/lib/noise_render_scale.glsl"

// Generate a dense log-luminance pyramid from deferred's colortex5 alpha
// before this program. Water continues to sample the untouched RGB LOD 0.
#if EYE_ADAPTATION == 1
const bool colortex5MipmapEnabled = true;
#endif

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 color;

void main() {
	vec4 scene = texture(colortex0, texcoord);
	#if DEBUG_VIEW > 0
	color = vec4(clamp(scene.rgb, 0.0, 1.0), sceneExposure);
	return;
	#endif
	vec3 finalColor = scene.rgb;
	vec2 screenNdc = noiseLogicalUv(texcoord, vec2(viewWidth, viewHeight)) * 2.0 - 1.0;
	float daylight = noiseDaylight(sunPosition, gbufferModelView);
	float nightFactor = noiseNight(daylight);

	float luminance = dot(finalColor, NOISE_LUMA);
	#if BLOOM == 1
	#if BLOOM_RESOLUTION == 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
	vec2 logicalTexcoord = noiseLogicalUv(texcoord, vec2(viewWidth, viewHeight));
	ivec2 storage = textureSize(noise_bloom_sampler, 0);
	ivec2 extent = noiseHalfScene(ivec2(viewWidth, viewHeight), storage);
	vec3 bloomContribution = texture(noise_bloom_sampler, noiseActiveUv(logicalTexcoord, extent, storage)).rgb;
	#else
	vec2 viewSize = vec2(viewWidth, viewHeight);
	vec2 pixel = 1.0 / viewSize;
	vec2 renderScale = noiseRenderScale2(viewSize);
	vec2 minUv = pixel * 0.5;
	vec2 maxUv = renderScale - pixel * 0.5;
	float resScale = max(viewHeight / 1080.0, 1.0);
	vec2 innerStep = pixel * (1.25 * resScale);
	vec3 blur = scene.rgb * 0.28;
	blur += texture(colortex0, clamp(texcoord + vec2( innerStep.x,  innerStep.y), minUv, maxUv)).rgb * 0.18;
	blur += texture(colortex0, clamp(texcoord + vec2(-innerStep.x,  innerStep.y), minUv, maxUv)).rgb * 0.18;
	blur += texture(colortex0, clamp(texcoord + vec2( innerStep.x, -innerStep.y), minUv, maxUv)).rgb * 0.18;
	blur += texture(colortex0, clamp(texcoord + vec2(-innerStep.x, -innerStep.y), minUv, maxUv)).rgb * 0.18;
	// colortex0 is HDR: bloom only genuinely bright pixels instead of lifting
	// ordinary torch-lit walls into a milky screen-wide veil.
	float bloomMask = smoothstep(0.90, 1.80, dot(blur, NOISE_LUMA));
	float bloomMedium = isEyeInWater == 0 ? 1.0 : (isEyeInWater == 1 ? 0.24 : 0.34);
	vec3 bloomContribution = blur * bloomMask * mix(0.055, 0.10, nightFactor) * bloomMedium;
	if (nightFactor > 0.0) {
		vec2 midStep = pixel * (4.25 * resScale);
		vec2 outerStep = pixel * (7.50 * resScale);
		vec3 wideBlur = vec3(0.0);
		wideBlur += texture(colortex0, clamp(texcoord + vec2( midStep.x, 0.0), minUv, maxUv)).rgb;
		wideBlur += texture(colortex0, clamp(texcoord + vec2(-midStep.x, 0.0), minUv, maxUv)).rgb;
		wideBlur += texture(colortex0, clamp(texcoord + vec2(0.0,  midStep.y), minUv, maxUv)).rgb;
		wideBlur += texture(colortex0, clamp(texcoord + vec2(0.0, -midStep.y), minUv, maxUv)).rgb;
		wideBlur += texture(colortex0, clamp(texcoord + vec2( outerStep.x,  outerStep.y), minUv, maxUv)).rgb;
		wideBlur += texture(colortex0, clamp(texcoord + vec2(-outerStep.x,  outerStep.y), minUv, maxUv)).rgb;
		wideBlur += texture(colortex0, clamp(texcoord + vec2( outerStep.x, -outerStep.y), minUv, maxUv)).rgb;
		wideBlur += texture(colortex0, clamp(texcoord + vec2(-outerStep.x, -outerStep.y), minUv, maxUv)).rgb;
		wideBlur *= 0.125;
		float nightBloomMask = smoothstep(0.72, 1.55, dot(wideBlur, NOISE_LUMA));
		bloomContribution += wideBlur * nightBloomMask * nightFactor * 0.105 * bloomMedium;
	}
	#endif
	#endif

	#ifdef NETHER
	finalColor = noiseNetherGrade(finalColor);
	#elif defined(END)
	finalColor = noiseEndGrade(finalColor);
	#else
	vec3 coolShadows = finalColor * vec3(0.91, 0.96, 1.04);
	vec3 sunlit = finalColor * vec3(1.06, 1.015, 0.94);
	finalColor = mix(coolShadows, sunlit, smoothstep(0.10, 0.68, luminance) * daylight + 0.20 * nightFactor);
	float nightShadowMask = (1.0 - smoothstep(0.10, 0.50, luminance)) * nightFactor;
	finalColor *= mix(vec3(1.0), vec3(0.82, 0.88, 0.96), nightShadowMask * 0.36);
	finalColor = mix(finalColor, finalColor * vec3(0.78, 0.86, 0.94), rainStrength * 0.38);
	#endif

	// Underwater absorption belongs to the camera medium, not to individual
	// water faces. Applying it once here avoids stacked translucent blue planes.
	if (isEyeInWater == 1) {
		float opaqueDepth = texture(depthtex1, texcoord).r;
		float waterDistance = far;
		if (opaqueDepth < 0.9999) {
			vec2 logicalUv = noiseUnjitterPhysicalUv(texcoord, vec2(viewWidth, viewHeight), frameCounter);
			vec4 underwaterView = gbufferProjectionInverse * vec4(logicalUv * 2.0 - 1.0, opaqueDepth * 2.0 - 1.0, 1.0);
			waterDistance = length(underwaterView.xyz / max(abs(underwaterView.w), 1e-6));
		}
		waterDistance = min(waterDistance, 96.0);
		vec3 transmittance = exp(-waterDistance * vec3(0.024, 0.010, 0.005));
		finalColor *= transmittance;
		float underwaterFog = 1.0 - exp(-waterDistance * 0.020);
		vec3 underwaterColor = mix(vec3(0.008, 0.040, 0.065), vec3(0.018, 0.115, 0.155), daylight);
		// The opaque surface behind water carries real Minecraft sky and block
		// light. Without this gate, fixed blue in-scattering made sealed flooded
		// caves brighter with distance even though the water surface was dark.
		vec2 underwaterLightMetadata = texture(colortex3, texcoord).gb;
		float underwaterSkyVisibility = smoothstep(0.14, 0.82,
			underwaterLightMetadata.x);
		float underwaterBlockVisibility = smoothstep(0.10, 0.82,
			underwaterLightMetadata.y);
		float underwaterLightVisibility = max(underwaterSkyVisibility,
			underwaterBlockVisibility);
		underwaterColor *= mix(0.006, 1.0, underwaterLightVisibility);
		finalColor = mix(finalColor, underwaterColor, underwaterFog * 0.82);
	} else if (isEyeInWater == 2) {
		float opaqueDepth = texture(depthtex1, texcoord).r;
		float lavaDistance = 12.0;
		if (opaqueDepth < 0.9999) {
			vec2 logicalUv = noiseUnjitterPhysicalUv(texcoord, vec2(viewWidth, viewHeight), frameCounter);
			vec4 lavaView = gbufferProjectionInverse * vec4(logicalUv * 2.0 - 1.0, opaqueDepth * 2.0 - 1.0, 1.0);
			lavaDistance = min(length(lavaView.xyz / max(abs(lavaView.w), 1e-6)), 12.0);
		}
		vec3 lavaTransmittance = exp(-lavaDistance * vec3(0.075, 0.30, 0.72));
		finalColor *= lavaTransmittance;
		float lavaFog = 1.0 - exp(-lavaDistance * 0.52);
		finalColor = mix(finalColor, vec3(1.24, 0.115, 0.008), lavaFog * 0.965);
	}

	// A single scene-referred controller owns global brightness. Stacking
	// Minecraft's eyeBrightness smoothing here made the whole image pulse while
	// walking across block-light boundaries.
	finalColor = noiseFilmic(finalColor * sceneExposure);
	#ifdef NETHER
	finalColor += vec3(0.014, 0.0040, 0.0022);
	#elif defined(END)
	finalColor += vec3(0.0045, 0.0040, 0.0120);
	#else
	finalColor += vec3(0.014, 0.015, 0.018) * nightFactor;
	#endif
	#if BLOOM == 1
	finalColor += bloomContribution;
	#endif

	#ifdef NETHER
	vec2 netherVignettePosition = screenNdc;
	float netherVignette = 1.0 - dot(netherVignettePosition, netherVignettePosition) * 0.065;
	finalColor *= clamp(netherVignette, 0.88, 1.0);
	#elif defined(END)
	vec2 endVignettePosition = screenNdc;
	float endVignette = 1.0 - dot(endVignettePosition, endVignettePosition) * 0.045;
	finalColor *= clamp(endVignette, 0.91, 1.0);
	#else
	// A night-only cinematic falloff frames warm village lights while leaving
	// the calibrated daytime image completely untouched.
	vec2 nightVignettePosition = screenNdc;
	float nightVignette = 1.0 - dot(nightVignettePosition, nightVignettePosition) * 0.055 * nightFactor;
	finalColor *= clamp(nightVignette, 0.90, 1.0);
	#endif

	#if VIGNETTE == 1
	vec2 vignettePosition = screenNdc;
	float vignette = 1.0 - dot(vignettePosition, vignettePosition) * mix(0.04, 0.08, nightFactor);
	finalColor *= clamp(vignette, 0.92, 1.0);
	#endif

	// Alpha transports unquantised exposure through the FP16 post chain;
	// display transparency is not used after this point.
	color = vec4(clamp(finalColor, 0.0, 1.0), sceneExposure);
}
