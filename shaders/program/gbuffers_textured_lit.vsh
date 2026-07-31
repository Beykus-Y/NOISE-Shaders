
#include "/lib/noise_render_scale.glsl"
uniform float viewWidth, viewHeight;
uniform int frameCounter;

out vec2 lmcoord;
out vec2 texcoord;
out vec4 glcolor;

void main() {
	gl_Position = ftransform();
	noiseTransformScenePosition(gl_Position, vec2(viewWidth, viewHeight), frameCounter);
	texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
	lmcoord = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
	glcolor = gl_Color;
}
