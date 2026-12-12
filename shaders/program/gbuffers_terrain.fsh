
uniform sampler2D lightmap;
uniform sampler2D gtexture;

uniform float alphaTestRef = 0.1;
uniform vec3 shadowLightPosition;
uniform vec3 sunPosition;
uniform vec3 fogColor;
uniform sampler2D shadowtex0;
uniform sampler2D shadowtex1;
uniform sampler2D shadowcolor0;
uniform mat4 shadowModelView;
uniform mat4 shadowProjection;
uniform vec3 cameraPosition;
uniform float frameTimeCounter;
uniform int frameCounter;
uniform int heldBlockLightValue;
uniform int heldItemId;
uniform int heldBlockLightValue2;
uniform int heldItemId2;
uniform float wetness;
uniform float rainStrength;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferModelView;
#ifdef IS_IRIS
uniform vec3 relativeEyePosition;
#else
// OptiFine has no player-to-camera offset. Zero is exact in first person and
// keeps held lighting camera-centred in unsupported third-person views.
const vec3 relativeEyePosition = vec3(0.0);
#endif

in vec2 lmcoord;
in vec2 texcoord;
in vec4 glcolor;
in vec3 normal;
in vec3 playerPosition;
in vec3 viewPosition;
flat in int blockMaterialId;

#include "/lib/noise_common.glsl"
#include "/lib/noise_options.glsl"
#include "/lib/noise_materials.glsl"
#include "/lib/noise_shadows.glsl"
#include "/lib/noise_voxel_lights.glsl"

/* RENDERTARGETS: 0,1,2,3 */
layout(location = 0) out vec4 color;
layout(location = 1) out vec4 normalData;
layout(location = 2) out vec4 albedoData;
layout(location = 3) out vec4 temporalShadowData;

void main() {
	color = texture(gtexture, texcoord) * glcolor;
	if (color.a < alphaTestRef) {
		discard;
	}
	vec3 terrainAlbedo = color.rgb;
	vec3 worldNormalInit = noiseSafeNormalize(mat3(gbufferModelViewInverse) * noiseSafeNormalize(normal, vec3(0.0, 1.0, 0.0)), vec3(0.0, 1.0, 0.0));
	bool isFoliageMat = (blockMaterialId >= 100 && blockMaterialId <= 103);
	normalData = vec4(worldNormalInit * 0.5 + 0.5, isFoliageMat ? 0.75 : 1.0);
	albedoData = vec4(clamp(terrainAlbedo, vec3(0.0), vec3(1.0)), 1.0);
	temporalShadowData = vec4(0.0, lmcoord.y, lmcoord.x, 1.0);
	vec3 lightmapColor = texture(lightmap, lmcoord).rgb;

	// The lightmap supplies only motivated Minecraft light. Make its low end
	// colder and its bright block-light range warmer and more concentrated.
	float localLight = noiseLocalLight(lmcoord);
	#if VOXEL_LIGHTING > 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
	float voxelFade = noiseVoxelGridMask(playerPosition, cameraPosition);
	localLight *= mix(1.0, 0.30, voxelFade);
	#endif
	vec3 worldPosition = playerPosition + cameraPosition;
	float lightFlicker = sin(worldPosition.x * 0.71 + worldPosition.z * 0.49 + frameTimeCounter * 8.0);
	lightFlicker += sin(worldPosition.x * 1.21 - worldPosition.z * 0.37 + frameTimeCounter * 13.0) * 0.5;
	vec3 heldLighting = noiseHeldLighting(playerPosition, relativeEyePosition,
		heldBlockLightValue, heldItemId, heldBlockLightValue2, heldItemId2);
	// Dynamic Hand Lighting 2.0 is applied post-directional-shadow in deferred1.fsh
	// so night moon shadows never crush held torch brightness. Keep heldLighting
	// here for caveIsolation so held-lit caves do not get darkened.
	color.rgb = noiseApplyLightmap(color.rgb, lightmapColor, localLight, vec3(0.0));
	color.rgb *= 1.0 + lightFlicker * 0.035 * localLight;

	// Sun and moon both provide a view-space light direction. This restores
	// readable block faces while allowing Minecraft's lightmap to remain the
	// primary source of ambient and block light.
	float daylight = noiseDaylight(sunPosition, gbufferModelView);
	float nightFactor = noiseNight(daylight);
	// Block light should remain visible in the sun, but must not make a whole
	// village look self-illuminated at noon.
	color.rgb *= mix(1.0, mix(0.54, 1.0, nightFactor), localLight);
	vec3 sunShadow = (daylight >= 0.999 && dot(normal, shadowLightPosition) <= 0.0)
		? vec3(0.0)
		: noiseSunShadow(shadowtex0, shadowtex1, shadowcolor0,
			shadowProjection, shadowModelView, gbufferModelViewInverse,
			playerPosition, normal, shadowLightPosition, frameCounter);
	float shadowVisibility = dot(clamp(sunShadow, vec3(0.0), vec3(1.0)), NOISE_LUMA);
	// Preserve directional visibility for contact shadows without another target.
	albedoData.a = shadowVisibility;
	float penumbraMask = smoothstep(0.001, 0.15, shadowVisibility)
		* (1.0 - smoothstep(0.85, 0.999, shadowVisibility));
	float animatedFoliage = 0.0;
	#if WIND == 1
	if (blockMaterialId == 100) animatedFoliage = 0.55;
	else if (blockMaterialId >= 101 && blockMaterialId <= 103) animatedFoliage = 0.90;
	#endif
	temporalShadowData.r = max(penumbraMask, animatedFoliage);
	color.rgb *= noiseDirectionalLightColored(normal, shadowLightPosition, daylight, sunShadow)
		* noiseDirectionalTint(daylight);
	color.rgb *= mix(vec3(1.0), vec3(1.10, 0.86, 0.62), nightFactor * localLight * 0.34);

	#if !defined NETHER && !defined END
	// Preserve NOISE's dark cave identity. Only sealed, unlit Overworld terrain
	// is deepened: skylight, Minecraft block light and held lights smoothly
	// remove the effect, so motivated illumination stays readable and cinematic.
	float heldLightVisibility = smoothstep(0.025, 0.42,
		max(heldLighting.r, max(heldLighting.g, heldLighting.b)));
	float caveIsolation = (1.0 - smoothstep(0.10, 0.70, lmcoord.y))
		* (1.0 - max(localLight, heldLightVisibility));
	color.rgb *= mix(1.0, CAVE_BRIGHTNESS, caveIsolation);
	#endif

	// Rain darkens and cools surfaces that face upward; a small sky sheen gives
	// wet ground a readable response without turning it into a mirror.
	vec3 worldNormal = normalize(mat3(gbufferModelViewInverse) * normalize(normal));
	float upwardSurface = smoothstep(0.20, 0.90, worldNormal.y);
	float rainWetness = max(wetness, rainStrength * 0.82);
	float wetSurface = rainWetness * upwardSurface;
	float puddlePattern = 0.54 + sin(worldPosition.x * 0.41) * sin(worldPosition.z * 0.37) * 0.18;
	puddlePattern += sin(worldPosition.x * 0.83 + worldPosition.z * 0.29) * 0.10;
	puddlePattern = clamp(puddlePattern, 0.0, 1.0);

	// Wet horizontal material is visibly darker and colder, with irregular
	// patches of dim sky sheen and subtle Fresnel/directional highlights.
	color.rgb *= mix(vec3(1.0), vec3(0.46, 0.60, 0.66), wetSurface * 0.82);
	float wetSheen = wetSurface * puddlePattern * smoothstep(0.25, 1.0, lmcoord.y);
	vec3 toCameraDir = noiseSafeNormalize(-viewPosition, vec3(0.0, 0.0, 1.0));
	vec3 safeViewNormal = noiseSafeNormalize(normal, vec3(0.0, 1.0, 0.0));
	float wetFresnel = pow(1.0 - clamp(dot(safeViewNormal, toCameraDir), 0.0, 1.0), 3.0);
	vec3 wetHalf = noiseSafeNormalize(toCameraDir + noiseSafeNormalize(shadowLightPosition, vec3(0.0, 1.0, 0.0)), vec3(0.0, 1.0, 0.0));
	float wetSpecular = pow(max(dot(safeViewNormal, wetHalf), 0.0), 36.0) * shadowVisibility;
	vec3 wetSkySheen = mix(vec3(0.045, 0.065, 0.085), vec3(0.11, 0.15, 0.19), daylight);
	color.rgb += wetSkySheen * wetSheen * mix(0.65, 1.65, wetFresnel);
	color.rgb += noiseDirectionalTint(daylight) * wetSpecular * wetSheen * mix(0.08, 0.24, daylight);

	// Authored cave materials are evaluated from the unlit texture so their
	// mineral pixels remain visible in darkness without making the host rock or
	// nearby walls self-illuminated. Their default HDR level stays below the
	// broad bloom threshold; the strength slider can deliberately restore it.
	vec3 caveEmission = noiseCaveMaterialEmission(blockMaterialId,
		terrainAlbedo, worldPosition, frameTimeCounter);
	float outdoorSuppression = mix(1.0, 0.52,
		daylight * smoothstep(0.30, 0.94, lmcoord.y));
	color.rgb += caveEmission * outdoorSuppression;

	// Emission colours are source-specific. They affect only the emitting
	// block; nearby illumination still follows the real Minecraft lightmap.
	float sourceFlicker = (0.91 + lightFlicker * 0.055) * mix(1.0, 0.34, daylight);
	if (blockMaterialId == 110) {
		color.rgb += vec3(1.00, 0.30, 0.055) * sourceFlicker * 0.72;
	} else if (blockMaterialId == 111) {
		color.rgb += vec3(0.035, 0.42, 0.82) * sourceFlicker * 0.62;
	} else if (blockMaterialId == 112) {
		color.rgb += vec3(0.88, 0.67, 0.28) * 0.30;
	} else if (blockMaterialId >= 140 && blockMaterialId <= 158) {
		color.rgb += noiseVoxelLightEmission(blockMaterialId) * 0.24;
	}

}
