
out vec2 lmcoord;
out vec2 texcoord;
out vec4 glcolor;
out float waveSignal;
out vec3 viewPosition;
out vec3 playerPosition;
out vec3 viewNormal;
flat out int blockMaterialId;

uniform float frameTimeCounter;
uniform mat4 gbufferModelViewInverse;
uniform vec3 cameraPosition;
uniform float viewWidth, viewHeight;
uniform int frameCounter;

#include "/lib/noise_options.glsl"
#include "/lib/noise_render_scale.glsl"

in vec2 mc_Entity;

void main() {
	vec4 vertex = gl_Vertex;
	blockMaterialId = int(mc_Entity.x);
	bool isLava = blockMaterialId == 113;

	// Evaluate height from continuous world coordinates. Shared vertices on
	// neighbouring water blocks receive exactly the same displacement.
	vec3 initialPlayerPosition = (gbufferModelViewInverse * gl_ModelViewMatrix * vertex).xyz;
	vec3 worldPosition = initialPlayerPosition + cameraPosition;
	float firstWave = sin(worldPosition.x * 0.42 + worldPosition.z * 0.27 + frameTimeCounter * 1.10);
	float secondWave = sin(worldPosition.x * 0.19 - worldPosition.z * 0.51 - frameTimeCounter * 0.67);
	float thirdWave = sin(worldPosition.x * 0.73 + worldPosition.z * 0.11 + frameTimeCounter * 0.43);
	waveSignal = isLava ? 0.0 : (firstWave + secondWave * 0.45 + thirdWave * 0.20) / 1.65;
	float topSurface = smoothstep(0.70, 0.98, gl_Normal.y);
	if (!isLava) vertex.y += waveSignal * 0.028 * topSurface * float(WAVES);

	vec4 viewVertex = gl_ModelViewMatrix * vertex;
	gl_Position = gl_ProjectionMatrix * viewVertex;
	noiseTransformScenePosition(gl_Position, vec2(viewWidth, viewHeight), frameCounter);
	viewPosition = viewVertex.xyz;
	playerPosition = (gbufferModelViewInverse * viewVertex).xyz;
	viewNormal = normalize(gl_NormalMatrix * gl_Normal);
	texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
	lmcoord = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
	glcolor = gl_Color;
}
