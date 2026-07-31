
#include "/lib/noise_render_scale.glsl"
uniform float viewWidth, viewHeight;
uniform int frameCounter;

out vec4 glcolor;

void main() {
	gl_Position = ftransform();
	noiseTransformScenePosition(gl_Position, vec2(viewWidth, viewHeight), frameCounter);
	glcolor = gl_Color;
}
