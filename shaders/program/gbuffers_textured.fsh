
uniform sampler2D lightmap;
uniform sampler2D gtexture;

uniform float alphaTestRef = 0.1;
uniform float rainStrength;
uniform int renderStage;

in vec2 lmcoord;
in vec2 texcoord;
in vec4 glcolor;

#include "/lib/noise_common.glsl"

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 color;

void main() {
	vec4 texturedColor = texture(gtexture, texcoord) * glcolor;
	color = texturedColor;
	color *= texture(lightmap, lmcoord);
	if (color.a < alphaTestRef) {
		discard;
	}

	// Vanilla rain impacts are upright blue sprites whose animation reads like a
	// bouncing bead. Suppress them into a short, dim surface trace; a material
	// shader cannot turn that billboard into physically spreading splash geometry.
	if (renderStage == MC_RENDER_STAGE_PARTICLES && rainStrength > 0.01) {
		float blueEvidence = smoothstep(-0.01, 0.10, texturedColor.b - texturedColor.r)
			* smoothstep(-0.02, 0.075, texturedColor.b - texturedColor.g)
			* smoothstep(0.08, 0.32, texturedColor.b);
		float splashMask = blueEvidence * rainStrength;
		float splashEnergy = max(dot(color.rgb, NOISE_LUMA), 0.06);
		vec3 surfaceTrace = vec3(0.22, 0.29, 0.36) * splashEnergy;
		color.rgb = mix(color.rgb, surfaceTrace, splashMask * 0.92);
		color.a *= mix(1.0, 0.10, splashMask);
	}
}
