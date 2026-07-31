
uniform sampler2D lightmap;

uniform float alphaTestRef = 0.1;
uniform float rainStrength;
uniform int renderStage;

in vec2 lmcoord;
in vec4 glcolor;

#include "/lib/noise_common.glsl"

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 color;

void main() {
	color = glcolor * texture(lightmap, lmcoord);
	if (color.a < alphaTestRef) {
		discard;
	}

	// Some renderer paths submit precipitation impacts without the particle
	// atlas. Apply the same restrained treatment there as a compatibility path.
	if (renderStage == MC_RENDER_STAGE_PARTICLES && rainStrength > 0.01) {
		float blueEvidence = smoothstep(-0.01, 0.10, glcolor.b - glcolor.r)
			* smoothstep(-0.02, 0.075, glcolor.b - glcolor.g)
			* smoothstep(0.08, 0.32, glcolor.b);
		float splashMask = blueEvidence * rainStrength;
		float splashEnergy = max(dot(color.rgb, NOISE_LUMA), 0.06);
		color.rgb = mix(color.rgb, vec3(0.22, 0.29, 0.36) * splashEnergy, splashMask * 0.92);
		color.a *= mix(1.0, 0.10, splashMask);
	}
}
