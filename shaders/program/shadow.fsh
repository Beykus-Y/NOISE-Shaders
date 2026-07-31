
uniform sampler2D gtexture;
uniform float alphaTestRef = 0.1;

#include "/lib/noise_shadow_space.glsl"

in vec2 texcoord;
in vec4 glcolor;

const int shadowMapResolution = 2048; // [1024 1536 2048 3072 4096]
// Ultra keeps chests, signs, mobs and other entities in the shadow pass for the
// full configured distance. Lower profiles can trade that range for performance.
const float entityShadowDistanceMul = 1.00; // [0.25 0.50 1.00]

layout(location = 0) out vec4 color;

void main() {
	#ifdef NETHER
	discard;
	#endif
	color = texture(gtexture, texcoord) * glcolor;
	if (color.a < alphaTestRef) {
		discard;
	}
}
