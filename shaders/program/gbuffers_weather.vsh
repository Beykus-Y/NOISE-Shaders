
#include "/lib/noise_render_scale.glsl"
uniform float viewWidth, viewHeight;
uniform int frameCounter;

out vec2 lmcoord;
out vec2 texcoord;
out vec4 glcolor;
out vec3 playerPosition;
out vec3 viewPosition;

uniform mat4 gbufferModelViewInverse;

void main() {
	vec4 viewVertex = gl_ModelViewMatrix * gl_Vertex;
	gl_Position = gl_ProjectionMatrix * viewVertex;
	noiseTransformScenePosition(gl_Position, vec2(viewWidth, viewHeight), frameCounter);
	texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
	lmcoord = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
	glcolor = gl_Color;
	viewPosition = viewVertex.xyz;
	playerPosition = (gbufferModelViewInverse * viewVertex).xyz;
}
