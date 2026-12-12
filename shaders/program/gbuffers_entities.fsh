
uniform sampler2D lightmap;
uniform sampler2D gtexture;
uniform vec4 entityColor;

uniform float alphaTestRef = 0.1;
uniform vec3 shadowLightPosition;
uniform vec3 sunPosition;
uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform sampler2D shadowtex0;
uniform sampler2D shadowtex1;
uniform sampler2D shadowcolor0;
uniform mat4 shadowModelView;
uniform mat4 shadowProjection;
uniform vec3 cameraPosition;
uniform int frameCounter;
uniform int heldBlockLightValue;
uniform int heldItemId;
uniform int heldBlockLightValue2;
uniform int heldItemId2;
#ifdef IS_IRIS
uniform int currentRenderedItemId;
uniform vec3 relativeEyePosition;
#else
// OptiFine does not expose the item represented by an arbitrary entity draw.
// Disable only that optional emission correction instead of reading an
// undefined uniform or applying the player's held item to every entity.
const int currentRenderedItemId = 0;
const vec3 relativeEyePosition = vec3(0.0);
#endif

in vec2 lmcoord;
in vec2 texcoord;
in vec4 glcolor;
in vec3 viewNormal;
in vec3 viewPosition;
in vec3 playerPosition;

#include "/lib/noise_common.glsl"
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
	vec3 entityWorldNormal = noiseSafeNormalize(mat3(gbufferModelViewInverse) * noiseSafeNormalize(viewNormal, vec3(0.0, 1.0, 0.0)), vec3(0.0, 1.0, 0.0));
	normalData = vec4(entityWorldNormal * 0.5 + 0.5, 1.0);
	temporalShadowData = vec4(0.0, lmcoord.y, lmcoord.x, 1.0);
	color.rgb = mix(color.rgb, entityColor.rgb, entityColor.a);
	vec3 entityAlbedo = color.rgb;
	albedoData = vec4(clamp(entityAlbedo, vec3(0.0), vec3(1.0)), 1.0);

	vec3 lightmapColor = texture(lightmap, lmcoord).rgb;
	float localLight = noiseLocalLight(lmcoord);
	#if VOXEL_LIGHTING > 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
	float voxelFade = noiseVoxelGridMask(playerPosition, cameraPosition);
	localLight *= mix(1.0, 0.30, voxelFade);
	#endif
	vec3 heldLighting = noiseHeldLighting(playerPosition, relativeEyePosition,
		heldBlockLightValue, heldItemId, heldBlockLightValue2, heldItemId2);
	color.rgb = noiseApplyLightmap(color.rgb, lightmapColor, localLight, vec3(0.0));

	float daylight = noiseDaylight(sunPosition, gbufferModelView);
	float nightFactor = noiseNight(daylight);
	color.rgb *= mix(1.0, mix(0.58, 1.0, nightFactor), localLight);
	vec3 sunShadow = (daylight >= 0.999 && dot(viewNormal, shadowLightPosition) <= 0.0)
		? vec3(0.0)
		: noiseSunShadow(shadowtex0, shadowtex1, shadowcolor0,
			shadowProjection, shadowModelView, gbufferModelViewInverse,
			playerPosition, viewNormal, shadowLightPosition, frameCounter);
	float shadowVisibility = dot(clamp(sunShadow, vec3(0.0), vec3(1.0)), NOISE_LUMA);
	// Preserve directional visibility for contact shadows without another target.
	albedoData.a = shadowVisibility;
	float penumbraMask = smoothstep(0.001, 0.15, shadowVisibility)
		* (1.0 - smoothstep(0.85, 0.999, shadowVisibility));
	// Iris exposes camera history but not the previous transform of every entity.
	temporalShadowData.r = max(penumbraMask, 0.35);
	color.rgb *= noiseDirectionalLightColored(viewNormal, shadowLightPosition, daylight, sunShadow)
		* noiseDirectionalTint(daylight);
	color.rgb *= mix(vec3(1.0), vec3(1.08, 0.87, 0.66), nightFactor * localLight * 0.28);
	#if !defined NETHER && !defined END
	// Unlit mobs should read as silhouettes, not as evenly illuminated cut-outs.
	// Real block light, held light and skylight restore their normal response.
	float heldLightVisibility = smoothstep(0.025, 0.42,
		max(heldLighting.r, max(heldLighting.g, heldLighting.b)));
	float caveIsolation = (1.0 - smoothstep(0.10, 0.70, lmcoord.y))
		* (1.0 - max(localLight, heldLightVisibility));
	color.rgb *= mix(1.0, CAVE_BRIGHTNESS * 0.82, caveIsolation);
	#endif
	float itemEmissionMask = smoothstep(0.28, 0.72, dot(entityAlbedo, NOISE_LUMA));
	if (currentRenderedItemId == 110) {
		color.rgb = max(color.rgb, entityAlbedo * vec3(1.04, 0.82, 0.56) * 0.72);
		color.rgb += vec3(1.10, 0.30, 0.040) * itemEmissionMask * 0.46;
	} else if (currentRenderedItemId == 111) {
		color.rgb = max(color.rgb, entityAlbedo * vec3(0.52, 0.76, 1.10) * 0.68);
		color.rgb += vec3(0.025, 0.38, 0.92) * itemEmissionMask * 0.42;
	} else if (currentRenderedItemId == 112) {
		color.rgb = max(color.rgb, entityAlbedo * vec3(1.00, 0.91, 0.70) * 0.70);
		color.rgb += vec3(0.82, 0.62, 0.22) * itemEmissionMask * 0.27;
	}

}
