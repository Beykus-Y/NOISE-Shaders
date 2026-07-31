
uniform sampler2D gtexture;

uniform float alphaTestRef = 0.1;
uniform vec3 fogColor;
uniform mat4 gbufferModelView;
uniform vec3 sunPosition;
uniform float far;
uniform float rainStrength;

in vec2 texcoord;
in vec4 glcolor;
in vec3 viewNormal;
in vec3 viewPosition;

#include "/lib/noise_common.glsl"

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 color;

void main() {
	#if defined(NETHER) || defined(END)
	discard;
	#else
	color = texture(gtexture, texcoord) * glcolor;
	if (color.a < alphaTestRef) {
		discard;
	}

	float daylight = noiseDaylight(sunPosition, gbufferModelView);
	float rainDarkening = mix(1.0, 0.58, rainStrength);
	vec3 cloudTint = mix(vec3(0.27, 0.285, 0.315), vec3(0.92, 0.95, 0.98), daylight);
	float sunFacing = max(dot(noiseSafeNormalize(viewNormal, vec3(0.0, 1.0, 0.0)), noiseSafeNormalize(sunPosition, vec3(0.0, 1.0, 0.0))), 0.0);
	float cloudLighting = mix(0.52, 1.04, pow(sunFacing, 0.70));
	color.rgb *= cloudTint * cloudLighting * rainDarkening;

	float horizonFog = smoothstep(0.35, 1.0, clamp(length(viewPosition) / far, 0.0, 1.0));
	vec3 horizonHaze = noiseAtmosphereColor(fogColor, daylight, rainStrength);
	color.rgb = mix(color.rgb, horizonHaze, horizonFog * 0.72);
	#endif
}
