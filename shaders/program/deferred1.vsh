
#include "/lib/noise_render_scale.glsl"

out vec2 texcoord;
uniform float viewWidth, viewHeight;

void main() {
	gl_Position = ftransform();
	texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
	noiseTransformPostPosition(gl_Position, texcoord, vec2(viewWidth, viewHeight));
}
