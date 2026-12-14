
uniform int renderStage;
uniform float viewHeight;
uniform float viewWidth;
uniform mat4 gbufferModelView;
uniform mat4 gbufferProjectionInverse;
uniform vec3 fogColor;
uniform vec3 skyColor;
uniform float rainStrength;
uniform vec3 sunPosition;
uniform vec3 moonPosition;
uniform int frameCounter;
uniform float frameTimeCounter;

in vec4 glcolor;

#include "/lib/noise_common.glsl"
#include "/lib/dimensions/noise_nether.glsl"
#include "/lib/dimensions/noise_end.glsl"
#include "/lib/noise_render_scale.glsl"

vec3 calcSkyColor(vec3 pos) {
	vec3 viewDirection = noiseSafeNormalize(pos, vec3(0.0, 0.0, -1.0));
	#ifdef NETHER
	vec3 worldDirection = noiseSafeNormalize(transpose(mat3(gbufferModelView)) * viewDirection,
		vec3(0.0, 0.0, -1.0));
	return noiseNetherSkyColor(worldDirection, fogColor, frameTimeCounter);
	#elif defined(END)
	vec3 worldDirection = noiseSafeNormalize(transpose(mat3(gbufferModelView)) * viewDirection,
		vec3(0.0, 0.0, -1.0));
	return noiseEndSkyColor(worldDirection, fogColor, frameTimeCounter);
	#else
	vec3 worldUp = noiseSafeNormalize(gbufferModelView[1].xyz, vec3(0.0, 1.0, 0.0));
	float upDot = dot(viewDirection, worldUp);
	float aboveHorizon = max(upDot, 0.0);
	vec3 sunDirection = noiseSafeNormalize(sunPosition, vec3(0.0, 1.0, 0.0));
	float sunHeight = dot(sunDirection, worldUp);
	float daylight = noiseDaylight(sunPosition, gbufferModelView);
	float twilight = (1.0 - smoothstep(0.02, 0.32, abs(sunHeight))) * (1.0 - daylight * 0.35);

	// A self-contained atmospheric sky: deep blue above, a brighter horizon,
	// and an original amber band when the sun is close to the horizon.
	vec3 nightZenith = vec3(0.024, 0.029, 0.038);
	vec3 dayZenith = vec3(0.075, 0.255, 0.545);
	vec3 nightHorizon = vec3(0.095, 0.102, 0.115);
	vec3 dayHorizon = vec3(0.48, 0.65, 0.80);
	vec3 zenith = mix(nightZenith, dayZenith, daylight);
	vec3 horizon = mix(nightHorizon, dayHorizon, daylight);
	horizon = mix(horizon, vec3(0.31, 0.27, 0.26), twilight * 0.38);

	float weatherHaze = rainStrength * 0.25;
	float horizonAmount = 1.0 - smoothstep(0.03, 0.50 + weatherHaze, aboveHorizon);
	vec3 sky = mix(zenith, horizon, horizonAmount);

	// The bright forward-scattering region keeps the horizon luminous around
	// the sun without drawing a second, artificial sun disk.
	float sunAlignment = clamp(dot(viewDirection, sunDirection), 0.0, 1.0);
	float sunGlow = smoothstep(0.72, 1.0, sunAlignment);
	sky += vec3(1.0, 0.74, 0.42) * sunGlow * daylight * 0.32;
	sky = noiseLowSunSky(sky, upDot, sunHeight, sunAlignment, rainStrength);
	float sunDisk = smoothstep(0.9990, 0.99972, sunAlignment);
	sky += vec3(1.0, 0.92, 0.74) * sunDisk * daylight * 3.0;
	vec3 moonDirection = noiseSafeNormalize(moonPosition, vec3(0.0, 1.0, 0.0));
	float nightVisibility = 1.0 - daylight;
	float moonAlignment = clamp(dot(viewDirection, moonDirection), 0.0, 1.0);
	float moonGlow = smoothstep(0.76, 0.995, moonAlignment);
	float moonAura = smoothstep(0.965, 0.9995, moonAlignment);
	sky += vec3(0.42, 0.46, 0.54) * moonGlow * nightVisibility * 0.075;
	sky += vec3(0.55, 0.61, 0.72) * moonAura * nightVisibility * 0.11;
	return sky;
	#endif
}

vec3 screenToView(vec3 screenPos) {
	vec4 ndcPos = vec4(screenPos, 1.0) * 2.0 - 1.0;
	vec4 tmp = gbufferProjectionInverse * ndcPos;
	float safeW = max(abs(tmp.w), 1e-6) * (tmp.w < 0.0 ? -1.0 : 1.0);
	return tmp.xyz / safeW;
}

/* RENDERTARGETS: 0,1,3 */
layout(location = 0) out vec4 color;
layout(location = 1) out vec4 normalData;
layout(location = 2) out vec4 lightMetadata;

void main() {
	// Mark only genuinely visible sky. Opaque terrain overwrites this metadata,
	// allowing later water and exposure passes to distinguish sky from cave fog.
	normalData = vec4(0.5, 0.5, 1.0, 0.0);
	lightMetadata = vec4(0.0, 1.0, 0.0, 1.0);
	if (renderStage == MC_RENDER_STAGE_STARS) {
		#if defined(NETHER) || defined(END)
		discard;
		#else
		vec3 worldUp = noiseSafeNormalize(gbufferModelView[1].xyz, vec3(0.0, 1.0, 0.0));
		float sunHeight = dot(noiseSafeNormalize(sunPosition, vec3(0.0, 1.0, 0.0)), worldUp);
		float nightVisibility = 1.0 - smoothstep(-0.08, 0.08, sunHeight);
		if (nightVisibility < 0.01 || rainStrength > 0.92) discard;
		color = vec4(clamp(glcolor.rgb * mix(0.55, 1.05, nightVisibility), 0.0, 1.0), glcolor.a * nightVisibility * (1.0 - rainStrength));
		#endif
	} else if (renderStage == MC_RENDER_STAGE_SKY || renderStage == MC_RENDER_STAGE_VOID) {
		vec2 physicalUv = gl_FragCoord.xy / vec2(viewWidth, viewHeight);
		vec2 logicalUv = noiseUnjitterPhysicalUv(physicalUv, vec2(viewWidth, viewHeight), frameCounter);
		vec3 direction = noiseSafeNormalize(screenToView(vec3(logicalUv, 1.0)), vec3(0.0, 0.0, -1.0));
		color = vec4(calcSkyColor(direction), 1.0);
	} else discard;
}
