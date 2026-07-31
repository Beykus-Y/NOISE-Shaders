
#include "/lib/noise_render_scale.glsl"
uniform float viewWidth, viewHeight;
uniform int frameCounter;

out vec2 texcoord;
out vec4 glcolor;
out vec3 viewNormal;
out vec3 viewPosition;

void main() {
	gl_Position = ftransform();
	noiseTransformScenePosition(gl_Position, vec2(viewWidth, viewHeight), frameCounter);
	texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
	glcolor = gl_Color;
	viewNormal = normalize(gl_NormalMatrix * gl_Normal);
	viewPosition = (gl_ModelViewMatrix * gl_Vertex).xyz;
}
