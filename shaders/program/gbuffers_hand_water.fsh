
uniform sampler2D lightmap;
uniform sampler2D gtexture;

uniform float alphaTestRef = 0.1;
uniform vec3 sunPosition;
uniform vec3 shadowLightPosition;
uniform mat4 gbufferModelView;

in vec2 lmcoord;
in vec2 texcoord;
in vec4 glcolor;
in vec3 viewNormal;

#include "/lib/noise_common.glsl"

/* RENDERTARGETS: 0,3 */
layout(location = 0) out vec4 color;

layout(location = 1) out vec4 handMaskData;

void main() {
	handMaskData = vec4(1.0, 0.0, 0.0, 0.0);
	color = texture(gtexture, texcoord) * glcolor;
	vec3 lightmapColor = texture(lightmap, lmcoord).rgb;
	float localLight = noiseLocalLight(lmcoord);
	color.rgb = noiseApplyLightmap(color.rgb, lightmapColor, localLight);
	if (color.a < alphaTestRef) {
		discard;
	}
	float daylight = noiseDaylight(sunPosition, gbufferModelView);
	float nightFactor = noiseNight(daylight);
	color.rgb *= mix(1.0, mix(0.58, 1.0, nightFactor), localLight);
	color.rgb *= noiseDirectionalLight(viewNormal, shadowLightPosition, daylight, 1.0) * noiseDirectionalTint(daylight);
}
