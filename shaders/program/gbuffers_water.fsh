
uniform sampler2D lightmap;
uniform sampler2D gtexture;
uniform sampler2D colortex4;
uniform sampler2D colortex5;
uniform sampler2D noisetex;
#define noiseCloudHeightMap colortex4
uniform sampler2D depthtex1;

uniform float alphaTestRef = 0.1;
uniform float far;
uniform vec3 fogColor;
uniform float rainStrength;
uniform vec3 sunPosition;
uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferProjection;
uniform mat4 gbufferProjectionInverse;
uniform float frameTimeCounter;
uniform float viewWidth;
uniform float viewHeight;
uniform vec3 cameraPosition;
#ifdef IS_IRIS
uniform vec3 relativeEyePosition;
#else
const vec3 relativeEyePosition = vec3(0.0);
#endif
uniform int heldBlockLightValue;
uniform int heldItemId;
uniform int heldBlockLightValue2;
uniform int heldItemId2;
uniform int frameCounter;
uniform int isEyeInWater;

in vec2 lmcoord;
in vec2 texcoord;
in vec4 glcolor;
in float waveSignal;
in vec3 viewPosition;
in vec3 playerPosition;
in vec3 viewNormal;
flat in int blockMaterialId;

#include "/lib/noise_common.glsl"
#include "/lib/noise_options.glsl"
#include "/lib/noise_clouds.glsl"
#include "/lib/noise_render_scale.glsl"

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 color;

vec3 reconstructViewPosition(vec2 uv, float depth) {
	vec2 logicalUv = noiseUnjitterPhysicalUv(uv, vec2(viewWidth, viewHeight), frameCounter);
	vec4 clip = vec4(logicalUv * 2.0 - 1.0, depth * 2.0 - 1.0, 1.0);
	vec4 view = gbufferProjectionInverse * clip;
	return view.xyz / max(view.w, 0.00001);
}

float noiseWaterViewZ(float depth) {
	float zNdc = depth * 2.0 - 1.0;
	float viewZ = gbufferProjectionInverse[2].z * zNdc + gbufferProjectionInverse[3].z;
	float viewW = gbufferProjectionInverse[2].w * zNdc + gbufferProjectionInverse[3].w;
	return viewZ / max(viewW, 1e-5);
}

vec2 rainRippleSlope(vec2 worldPosition, float strength, out float ringMask) {
	// Work in a rotated, non-block-sized lattice. The first version used cells
	// close to one Minecraft block and its otherwise hidden distribution became
	// visible as a square grid once reflections reacted to the ripple normals.
	const float cellSize = 2.37;
	const mat2 worldToRipple = mat2(0.8192, 0.5736, -0.5736, 0.8192);
	const mat2 rippleToWorld = mat2(0.8192, -0.5736, 0.5736, 0.8192);
	vec2 ripplePosition = worldToRipple * worldPosition;
	vec2 gridPosition = ripplePosition / cellSize;
	vec2 baseCell = floor(gridPosition);
	vec2 slope = vec2(0.0);
	ringMask = 0.0;

	for (int y = -1; y <= 1; ++y) {
		for (int x = -1; x <= 1; ++x) {
			vec2 cell = baseCell + vec2(x, y);
			float seed = noiseHash(cell + 11.73);
			vec2 impactOffset = vec2(
				noiseHash(cell * 1.37 + 3.19),
				noiseHash(cell * 1.91 + 7.61)
			);
			vec2 impactPosition = (cell + impactOffset) * cellSize;
			vec2 fromImpact = ripplePosition - impactPosition;
			float impactDistance = length(fromImpact);

			float age = fract(frameTimeCounter * mix(0.54, 0.76, seed) + seed * 9.31);
			float activityThreshold = mix(0.88, 0.40, strength);
			float activeImpact = smoothstep(activityThreshold - 0.08,
				activityThreshold + 0.08, noiseHash(cell * 2.41 + 17.17));
			float lifetime = smoothstep(0.015, 0.085, age)
				* (1.0 - smoothstep(0.68, 0.98, age));
			float radius = mix(0.025, 0.70, age);
			// Candidate identities change at lattice boundaries. Their distance
			// derivatives can spike there; without an upper bound fwidth turns the
			// boundary itself into a broad square ring. Keep enough derivative AA
			// for real circles while rejecting those discontinuity spikes.
			float width = clamp(fwidth(impactDistance) * 1.25, 0.014, 0.052);
			float distanceFromRing = impactDistance - radius;
			float ring = 1.0 - smoothstep(width, width * 2.35, abs(distanceFromRing));
			float visibility = activeImpact * lifetime;

			// Opposite slopes on either side of the crest bend reflections into a
			// ring instead of merely drawing a bright circle over the water.
			vec2 radialDirection = impactDistance > 0.0001
				? fromImpact / impactDistance : vec2(0.0);
			float signedSlope = clamp(distanceFromRing / max(width, 0.0001), -1.0, 1.0);
			slope += radialDirection * signedSlope * ring * visibility;
			ringMask = max(ringMask, ring * visibility);
		}
	}
	return rippleToWorld * slope;
}

vec3 waterNormal(vec3 flatNormal, float waveVisibility) {
	#if WAVES == 0
	return flatNormal;
	#else
	vec3 worldPosition = (gbufferModelViewInverse * vec4(viewPosition, 1.0)).xyz + cameraPosition;
	vec3 worldNormal = normalize(mat3(gbufferModelViewInverse) * flatNormal);
	float p = worldPosition.x * 0.42 + worldPosition.z * 0.27 + frameTimeCounter * 1.10;
	float q = worldPosition.x * 0.19 - worldPosition.z * 0.51 - frameTimeCounter * 0.67;
	float r = worldPosition.x * 0.73 + worldPosition.z * 0.11 + frameTimeCounter * 0.43;
	vec3 perturbation = vec3(
		cos(p) * 0.055 + cos(q) * 0.020 + cos(r) * 0.010,
		0.0,
		cos(p) * 0.036 - cos(q) * 0.048 + cos(r) * 0.014
	);
	worldNormal = normalize(worldNormal + perturbation * waveVisibility);
	return normalize(mat3(gbufferModelView) * worldNormal);
	#endif
}

vec3 skyReflection(vec3 rayDirection, float daylight) {
	vec3 worldRay = normalize(mat3(gbufferModelViewInverse) * rayDirection);
	float horizon = smoothstep(-0.12, 0.48, worldRay.y);
	#ifdef NETHER
	vec3 netherFog = noiseAtmosphereColor(fogColor, 0.0, 0.0);
	return mix(netherFog * 0.32, netherFog * 0.74, 1.0 - horizon);
	#elif defined(END)
	vec3 endFog = noiseAtmosphereColor(fogColor, 0.0, 0.0);
	vec3 endZenith = vec3(0.008, 0.006, 0.026);
	return mix(endFog * 0.72, endZenith, horizon);
	#else
	vec3 zenith = mix(vec3(0.025, 0.030, 0.040), vec3(0.050, 0.23, 0.54), daylight);
	vec3 horizonColor = mix(vec3(0.090, 0.098, 0.112), vec3(0.62, 0.74, 0.84), daylight);
	vec3 sky = mix(horizonColor, zenith, horizon);
	vec3 sunWorldDirection = noiseSafeNormalize(mat3(gbufferModelViewInverse) * sunPosition,
		vec3(0.0, 1.0, 0.0));
	sky = noiseLowSunSky(sky, worldRay.y, sunWorldDirection.y,
		dot(worldRay, sunWorldDirection), rainStrength);
	#if CLOUD_QUALITY > 0
	vec4 cloudLayer = noiseCloudLayer(worldRay, cameraPosition, sunWorldDirection,
		daylight, rainStrength, frameTimeCounter, gl_FragCoord.xy,
		frameCounter, true);
	sky = mix(sky, cloudLayer.rgb, cloudLayer.a);
	#endif
	return sky;
	#endif
}

bool traceScreenSpaceReflection(
	vec3 rayOrigin,
	vec3 rayDirection,
	out vec2 reflectionUv,
	out float confidence,
	out float hitDistance
) {
	#if REFLECTIONS == 2
	const int stepCount = 48;
	const int refinementCount = 6;
	const float maximumDistance = 64.0;
	#else
	const int stepCount = 28;
	const int refinementCount = 4;
	const float maximumDistance = 32.0;
	#endif

	confidence = 0.0;
	hitDistance = 0.0;
	reflectionUv = vec2(0.0);
	float travel = 0.12;
	float previousTravel = 0.04;
	float previousDelta = 10000.0;

	vec2 viewSize = vec2(viewWidth, viewHeight);
	for (int stepIndex = 0; stepIndex < stepCount; ++stepIndex) {
		if (travel > maximumDistance) break;
		vec3 rayPosition = rayOrigin + rayDirection * travel;
		if (rayPosition.z > -0.055) break;

		vec4 clip = gbufferProjection * vec4(rayPosition, 1.0);
		if (clip.w <= 0.00001) break;
		vec2 logicalUv = clip.xy / clip.w * 0.5 + 0.5;
		if (any(lessThanEqual(logicalUv, vec2(0.002))) || any(greaterThanEqual(logicalUv, vec2(0.998)))) break;
		vec2 uv = noiseProjectPhysicalUv(logicalUv, viewSize, frameCounter);

		float sceneDepth = texture(depthtex1, uv).r;
		if (sceneDepth < 0.9999) {
			float sceneViewZ = noiseWaterViewZ(sceneDepth);
			float depthDelta = rayPosition.z - sceneViewZ;
			float stepLength = travel - previousTravel;
			float thickness = 0.055 + stepLength * 1.35 + travel * 0.006;

			if (depthDelta <= 0.0 && (previousDelta > 0.0 || abs(depthDelta) < thickness)) {
				float lowTravel = previousTravel;
				float highTravel = travel;
				vec2 refinedUv = uv;

				for (int refinementIndex = 0; refinementIndex < refinementCount; ++refinementIndex) {
					float middleTravel = (lowTravel + highTravel) * 0.5;
					vec3 middlePosition = rayOrigin + rayDirection * middleTravel;
					vec4 middleClip = gbufferProjection * vec4(middlePosition, 1.0);
					refinedUv = noiseProjectPhysicalUv(middleClip.xy / middleClip.w * 0.5 + 0.5, viewSize, frameCounter);
					float middleDepth = texture(depthtex1, refinedUv).r;
					if (middleDepth >= 0.9999) {
						lowTravel = middleTravel;
						continue;
					}
					float middleSceneZ = noiseWaterViewZ(middleDepth);
					float middleDelta = middlePosition.z - middleSceneZ;
					if (middleDelta > 0.0) lowTravel = middleTravel;
					else highTravel = middleTravel;
				}

				vec3 hitRayPosition = rayOrigin + rayDirection * highTravel;
				vec4 hitClip = gbufferProjection * vec4(hitRayPosition, 1.0);
				refinedUv = noiseProjectPhysicalUv(hitClip.xy / hitClip.w * 0.5 + 0.5, viewSize, frameCounter);
				float hitDepth = texture(depthtex1, refinedUv).r;
				if (hitDepth < 0.9999) {
					vec3 hitScenePosition = reconstructViewPosition(refinedUv, hitDepth);
					float hitError = abs(hitRayPosition.z - hitScenePosition.z);
					float acceptedThickness = 0.10 + highTravel * 0.018;
					float distanceOrder = length(hitScenePosition) - length(rayOrigin);
					if (hitError < acceptedThickness && distanceOrder > -1.5) {
						vec2 refinedLogicalUv = noiseUnjitterPhysicalUv(refinedUv, viewSize, frameCounter);
						float edgeDistance = min(min(refinedLogicalUv.x, 1.0 - refinedLogicalUv.x), min(refinedLogicalUv.y, 1.0 - refinedLogicalUv.y));
						float edgeFade = smoothstep(0.012, 0.105, edgeDistance);
						float distanceFade = 1.0 - smoothstep(maximumDistance * 0.68, maximumDistance, highTravel);
						float hitFade = 1.0 - smoothstep(acceptedThickness * 0.35, acceptedThickness, hitError);
						reflectionUv = refinedUv;
						hitDistance = highTravel;
						confidence = edgeFade * distanceFade * hitFade;
						return confidence > 0.001;
					}
				}
			}
			previousDelta = depthDelta;
		}

		previousTravel = travel;
		travel = travel * 1.18 + 0.07;
	}
	return false;
}

vec3 sampleSceneReflection(vec2 uv, float hitDistance) {
	vec2 pixel = 1.0 / vec2(viewWidth, viewHeight);
	float blurPixels = (REFLECTIONS == 2 ? 0.70 : 1.05) + min(hitDistance * 0.018, 1.25);
	vec2 radius = pixel * blurPixels;
	vec2 hi = noiseRenderScale2(vec2(viewWidth, viewHeight)) - pixel * 0.5;
	vec3 reflection = textureLod(colortex5, clamp(uv, pixel * 0.5, hi), 0.0).rgb * 0.50;
	reflection += textureLod(colortex5, clamp(uv + vec2(radius.x, 0.0), pixel * 0.5, hi), 0.0).rgb * 0.125;
	reflection += textureLod(colortex5, clamp(uv - vec2(radius.x, 0.0), pixel * 0.5, hi), 0.0).rgb * 0.125;
	reflection += textureLod(colortex5, clamp(uv + vec2(0.0, radius.y), pixel * 0.5, hi), 0.0).rgb * 0.125;
	reflection += textureLod(colortex5, clamp(uv - vec2(0.0, radius.y), pixel * 0.5, hi), 0.0).rgb * 0.125;
	return reflection;
}

void main() {
	vec4 waterTexture = texture(gtexture, texcoord) * glcolor;
	// Attenuate waves once their phase changes by several radians per pixel.
	float footprint = max(length(dFdx(playerPosition.xz)), length(dFdy(playerPosition.xz)));
	float waveVisibility = float(WAVES) * (1.0 - smoothstep(1.0, 5.0, footprint));
	if (waterTexture.a < alphaTestRef) discard;
	vec3 worldPosition = playerPosition + cameraPosition;

	vec3 lighting = texture(lightmap, lmcoord).rgb;
	vec3 heldLighting = noiseHeldLighting(playerPosition, relativeEyePosition,
		heldBlockLightValue, heldItemId, heldBlockLightValue2, heldItemId2);
	lighting = sqrt(lighting * lighting + heldLighting * heldLighting);
	float daylight = noiseDaylight(sunPosition, gbufferModelView);
	float nightFactor = noiseNight(daylight);
	bool cameraUnderwater = isEyeInWater == 1;
	// Minecraft's sky-light coordinate is a cheap but reliable cave mask.
	// It prevents an underground stream from reflecting a bright outdoor sky.
	float skyVisibility = smoothstep(0.20, 0.92, lmcoord.y);
	// Use raw light coordinates here. The sampled lightmap intentionally has a
	// small ambient floor, which must not be interpreted as real cave lighting.
	float blockLightVisibility = smoothstep(0.10, 0.82, lmcoord.x);
	float heldLightVisibility = smoothstep(0.01, 0.55,
		dot(heldLighting, NOISE_LUMA));
	float localIllumination = max(blockLightVisibility, heldLightVisibility);
	float outdoorVisibility = skyVisibility * mix(0.06, 1.0, daylight);
	float waterVisibility = max(outdoorVisibility, localIllumination);

	if (blockMaterialId == 113) {
		// Lava is emissive fluid, not red water: no water absorption, waves,
		// Fresnel, shoreline foam, sky reflection, or screen-space reflection.
		float lavaLuminance = dot(waterTexture.rgb, NOISE_LUMA);
		float lavaDetail = smoothstep(0.08, 0.88, lavaLuminance);
		vec3 lavaTint = mix(vec3(0.68, 0.032, 0.006), vec3(1.34, 0.32, 0.025), lavaDetail);
		vec3 lavaWorldPosition = (gbufferModelViewInverse * vec4(viewPosition, 1.0)).xyz + cameraPosition;
		float lavaPulse = sin(frameTimeCounter * 1.7 + lavaWorldPosition.x * 0.31 + lavaWorldPosition.z * 0.23) * 0.026;
		vec3 lavaColor = mix(waterTexture.rgb, lavaTint, 0.58) * (0.96 + lavaPulse);
		lavaColor *= mix(vec3(0.92), lighting, 0.12);

		float lavaDistance = clamp(length(viewPosition) / far, 0.0, 1.0);
		float lavaFog = 1.0 - exp(-pow(lavaDistance * 1.12, 2.0) * (0.64 + rainStrength * 0.92 + nightFactor * 0.48));
		lavaColor = mix(lavaColor, noiseAtmosphereColor(fogColor, daylight, rainStrength), lavaFog);
		color = vec4(max(lavaColor, vec3(0.10, 0.006, 0.001)), waterTexture.a);
		return;
	}

	vec3 litWater = waterTexture.rgb * lighting;
	float waterLuminance = dot(litWater, NOISE_LUMA);
	vec3 shallowWater = mix(vec3(waterLuminance), litWater, 0.52) * mix(vec3(0.38, 0.48, 0.60), vec3(0.57, 0.74, 0.75), daylight);

	vec2 screenUv = gl_FragCoord.xy / vec2(viewWidth, viewHeight);
	float bottomDepth = texture(depthtex1, screenUv).r;
	float waterThickness = 18.0;
	if (bottomDepth < 1.0) {
		vec3 bottomPosition = reconstructViewPosition(screenUv, bottomDepth);
		waterThickness = clamp(length(bottomPosition - viewPosition), 0.0, 18.0);
	}
	float depthAbsorption = 1.0 - exp(-waterThickness * 0.24);
	vec3 deepWater = mix(vec3(0.018, 0.065, 0.115), vec3(0.018, 0.125, 0.205), daylight);
	vec3 waterColor = mix(shallowWater, deepWater, depthAbsorption * 0.90);
	// Absorption changes hue but cannot create light. Keep only a tiny visual
	// floor in a sealed cave so unlit deep water no longer looks emissive.
	waterColor *= mix(0.004, 1.0, waterVisibility);
	waterColor *= 1.0 + waveVisibility * waveSignal * 0.030;
	float waveCrest = smoothstep(0.55, 1.0, waveSignal) * waveVisibility;
	waterColor += vec3(0.08, 0.12, 0.14) * waveCrest * 0.12
		* waterVisibility;

	vec3 normal = normalize(viewNormal);
	vec3 authoredWorldNormal = normalize(mat3(gbufferModelViewInverse) * normal);
	float topWaterSurface = smoothstep(0.72, 0.98, authoredWorldNormal.y);
	vec3 toCamera = normalize(-viewPosition);
	if (dot(normal, toCamera) < 0.0) normal = -normal;
	vec3 flatNormal = normal;
	normal = waterNormal(normal, waveVisibility);
	float rainRing = 0.0;
	float rippleDistanceFade = 1.0 - smoothstep(18.0, 28.0, length(viewPosition));
	float rippleVisibility = rainStrength * skyVisibility * topWaterSurface
		* rippleDistanceFade * (cameraUnderwater ? 0.0 : 1.0);
	if (rippleVisibility > 0.001) {
		vec2 rippleSlope = rainRippleSlope(worldPosition.xz, rainStrength, rainRing);
		vec3 rippleWorldNormal = normalize(mat3(gbufferModelViewInverse) * normal
			+ vec3(-rippleSlope.x, 0.0, -rippleSlope.y) * rippleVisibility * 0.13);
		normal = normalize(mat3(gbufferModelView) * rippleWorldNormal);
		rainRing *= rippleVisibility;
	}
	float fresnel = 0.025 + 0.975 * pow(1.0 - clamp(dot(normal, toCamera), 0.0, 1.0), 5.0);
	// Use a calmer normal for environment projection. Full wave normals still
	// drive highlights, but the reflected landscape no longer swims around.
	vec3 reflectionNormal = normalize(mix(flatNormal, normal, REFLECTIONS == 2 ? 0.34 : 0.20));
	vec3 reflectionDirection = normalize(reflect(normalize(viewPosition), reflectionNormal));

	#if REFLECTIONS > 0
	if (!cameraUnderwater) {
		vec3 darkEnvironment = deepWater * mix(0.001, 0.30, waterVisibility);
		vec3 reflectionColor = darkEnvironment;
		float reflectionAmount = mix(REFLECTIONS == 2 ? 0.08 : 0.065,
			REFLECTIONS == 2 ? 0.92 : 0.80, fresnel);
		vec2 reflectionUv;
		float mirrorConfidence = 0.0;
		float reflectionHitDistance = 0.0;
		bool ssrHit = false;
		vec3 reflectionOrigin = viewPosition + reflectionNormal * 0.065 + reflectionDirection * 0.08;
		// Trace SSR before evaluating sky/cloud reflections so full-confidence
		// terrain hits can skip the expensive cloud reflection raymarch.
		if (reflectionAmount > 0.105 && waterVisibility > 0.008 &&
			dot(reflectionDirection, reflectionNormal) > 0.001) {
			ssrHit = traceScreenSpaceReflection(reflectionOrigin, reflectionDirection,
				reflectionUv, mirrorConfidence, reflectionHitDistance);
		}
		float ssrBlend = ssrHit ? mirrorConfidence * (REFLECTIONS == 2 ? 0.96 : 0.86) : 0.0;
		if (skyVisibility > 0.002 && ssrBlend < 0.985) {
			reflectionColor = mix(darkEnvironment,
				skyReflection(reflectionDirection, daylight), skyVisibility);
		}
		if (ssrBlend > 0.001) {
			vec3 sceneReflection = sampleSceneReflection(reflectionUv, reflectionHitDistance);
			reflectionColor = mix(reflectionColor, sceneReflection, ssrBlend);
		}
		// Water is only strongly mirror-like at grazing angles. The old fixed
		// 25-38% minimum made unlit cave water glow blue.
		waterColor = mix(waterColor, reflectionColor, reflectionAmount);
	}
	#endif

	vec3 lightDirection = normalize(sunPosition);
	vec3 halfVector = noiseSafeNormalize(toCamera + lightDirection, vec3(0.0));
	float sunGlint = pow(max(dot(normal, halfVector), 0.0), REFLECTIONS == 2 ? 180.0 : 96.0);
	if (!cameraUnderwater) {
		waterColor += vec3(1.0, 0.84, 0.62) * sunGlint * daylight * skyVisibility * (REFLECTIONS == 2 ? 0.70 : 0.42);
		vec3 moonDirection = -lightDirection;
		vec3 moonHalf = noiseSafeNormalize(toCamera + moonDirection, vec3(0.0));
		float moonGlint = pow(max(dot(normal, moonHalf), 0.0), REFLECTIONS == 2 ? 140.0 : 80.0);
		waterColor += vec3(0.55, 0.68, 0.88) * moonGlint * nightFactor * skyVisibility * (REFLECTIONS == 2 ? 0.16 : 0.10);
	}
	// A small motivated highlight keeps the impact readable when the reflected
	// environment is dark. It follows local lighting and never becomes emissive.
	vec3 rippleTint = mix(vec3(0.38, 0.52, 0.64), vec3(0.90, 0.68, 0.43),
		localIllumination * nightFactor * 0.45);
	waterColor += rippleTint * rainRing * waterVisibility * 0.065;

	// A restrained bright edge helps shallow banks read as a water surface.
	float shorelineFoam = (1.0 - smoothstep(0.18, 1.10, waterThickness)) * smoothstep(0.15, 0.75, abs(normal.y));
	if (!cameraUnderwater) {
		// Preserve the authored daytime shoreline, but local cave light only
		// reveals a restrained edge. Previously every shallow unlit water block
		// received 18% white and looked like a glowing sheet of ice.
		float shorelineLighting = max(outdoorVisibility,
			localIllumination * 0.22);
		waterColor = mix(waterColor, vec3(0.68, 0.82, 0.88),
			shorelineFoam * 0.18 * shorelineLighting);
	}

	float distanceFraction = clamp(length(viewPosition) / far, 0.0, 1.0);
	float weatherDensity = 0.64 + rainStrength * 0.92 + nightFactor * 0.48;
	float waterFog = 1.0 - exp(-pow(distanceFraction * 1.12, 2.0) * weatherDensity);
	vec3 outdoorFogColor = noiseAtmosphereColor(fogColor, daylight, rainStrength);
	vec3 caveFogColor = deepWater * mix(0.001, 0.22, waterVisibility);
	vec3 waterFogColor = mix(caveFogColor, outdoorFogColor, skyVisibility);
	waterColor = mix(waterColor, waterFogColor, waterFog);
	float surfaceOpacity = mix(0.56, 0.94, depthAbsorption);
	#if REFLECTIONS > 0
	if (!cameraUnderwater) {
		surfaceOpacity = max(surfaceOpacity, mix(REFLECTIONS == 2 ? 0.70 : 0.62, 0.92, fresnel));
	}
	#endif
	if (cameraUnderwater) surfaceOpacity *= 0.58;
	color = vec4(clamp(waterColor, 0.0, 1.0), waterTexture.a * surfaceOpacity);
}
