
uniform sampler2D gtexture;

uniform float alphaTestRef = 0.1;
uniform int renderStage;
uniform vec3 sunPosition;
uniform mat4 gbufferModelView;

in vec2 texcoord;
in vec4 glcolor;

#include "/lib/noise_common.glsl"

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 color;

void main() {
	#if defined(NETHER) || defined(END)
	discard;
	#else
	// The sun is authored analytically in skybasic. Only the actual moon draw
	// is accepted here, so the sunset sun can no longer be tinted as a moon.
	if (renderStage != MC_RENDER_STAGE_MOON) discard;
	vec3 worldUp = noiseSafeNormalize(gbufferModelView[1].xyz, vec3(0.0, 1.0, 0.0));
	float sunHeight = dot(noiseSafeNormalize(sunPosition, vec3(0.0, 1.0, 0.0)), worldUp);
	float nightVisibility = 1.0 - smoothstep(-0.08, 0.08, sunHeight);
	if (nightVisibility < 0.01) discard;
	vec4 moon = texture(gtexture, texcoord) * glcolor;
	float moonLuminance = dot(moon.rgb, NOISE_LUMA);
	float moonMask = smoothstep(0.025, 0.20, moonLuminance) * moon.a;
	if (moonMask < alphaTestRef) discard;
	vec3 moonWhite = mix(moon.rgb, vec3(0.82, 0.86, 0.92) * moonLuminance, 0.64);
	color = vec4(moonWhite * 1.42 * nightVisibility, moonMask * nightVisibility);
	#endif
}
