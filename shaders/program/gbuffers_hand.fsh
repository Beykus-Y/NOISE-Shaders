
uniform sampler2D lightmap;
uniform sampler2D gtexture;

uniform float alphaTestRef = 0.1;
uniform vec3 sunPosition;
uniform vec3 shadowLightPosition;
uniform mat4 gbufferModelView;
#ifdef IS_IRIS
uniform int currentRenderedItemId;
#else
uniform int heldItemId;
uniform int heldItemId2;
#endif

in vec2 lmcoord;
in vec2 texcoord;
in vec4 glcolor;
in vec3 viewNormal;

#include "/lib/noise_common.glsl"

/* RENDERTARGETS: 0,3 */
layout(location = 0) out vec4 color;
layout(location = 1) out vec4 handMaskData;

int noiseRenderedHeldItemId() {
	#ifdef IS_IRIS
	return currentRenderedItemId;
	#else
	// OptiFine cannot identify which hand is being drawn. The mapping is still
	// unambiguous when only one hand contains a mapped light, or both match.
	if (heldItemId == 0) return heldItemId2;
	if (heldItemId2 == 0 || heldItemId == heldItemId2) return heldItemId;
	return 0;
	#endif
}

void main() {
	color = texture(gtexture, texcoord) * glcolor;
	if (color.a < alphaTestRef) {
		discard;
	}
	// Mark hand pixels with colortex3.a = 0.0 so TAA reliably excludes them.
	handMaskData = vec4(1.0, 0.0, 0.0, 0.0);
	vec3 itemAlbedo = color.rgb;
	vec3 lightmapColor = texture(lightmap, lmcoord).rgb;
	float localLight = noiseLocalLight(lmcoord);
	color.rgb = noiseApplyLightmap(color.rgb, lightmapColor, localLight);

	float daylight = noiseDaylight(sunPosition, gbufferModelView);
	float nightFactor = noiseNight(daylight);
	color.rgb *= mix(1.0, mix(0.58, 1.0, nightFactor), localLight);
	color.rgb *= noiseDirectionalLight(viewNormal, shadowLightPosition, daylight, 1.0) * noiseDirectionalTint(daylight);
	color.rgb *= mix(vec3(1.0), vec3(1.06, 0.88, 0.69), nightFactor * localLight * 0.24);

	// Derive emission from the unlit texture. Using the already darkened result
	// made a held torch black until an unrelated placed light illuminated it.
	float itemEmissionMask = smoothstep(0.28, 0.72, dot(itemAlbedo, NOISE_LUMA));
	int renderedItemId = noiseRenderedHeldItemId();
	if (renderedItemId == 110) {
		color.rgb = max(color.rgb, itemAlbedo * vec3(1.04, 0.82, 0.56) * 0.78);
		color.rgb += vec3(1.10, 0.30, 0.040) * itemEmissionMask * 0.52;
	} else if (renderedItemId == 111) {
		color.rgb = max(color.rgb, itemAlbedo * vec3(0.52, 0.76, 1.10) * 0.72);
		color.rgb += vec3(0.025, 0.38, 0.92) * itemEmissionMask * 0.48;
	} else if (renderedItemId == 112) {
		color.rgb = max(color.rgb, itemAlbedo * vec3(1.00, 0.91, 0.70) * 0.74);
		color.rgb += vec3(0.82, 0.62, 0.22) * itemEmissionMask * 0.30;
	}
	color.a = 1.0;
}
