
out vec2 lmcoord;
out vec2 texcoord;
out vec4 glcolor;
out vec3 normal;
out vec3 playerPosition;
out vec3 viewPosition;
flat out int blockMaterialId;

uniform mat4 gbufferModelViewInverse;
uniform vec3 cameraPosition;
uniform float frameTimeCounter;
uniform float viewWidth, viewHeight;
uniform int frameCounter;

#include "/lib/noise_options.glsl"
#include "/lib/noise_render_scale.glsl"

in vec2 mc_Entity;
in vec4 at_midBlock;

void main() {
	vec4 vertex = gl_Vertex;
	vec3 localPlayerPosition = (gbufferModelViewInverse * gl_ModelViewMatrix * vertex).xyz;
	vec3 worldPosition = localPlayerPosition + cameraPosition;

	float blockId = mc_Entity.x;
	blockMaterialId = int(blockId);
	float leaves = 1.0 - step(0.5, abs(blockId - 100.0));
	float shortPlants = 1.0 - step(0.5, abs(blockId - 101.0));
	float tallLower = 1.0 - step(0.5, abs(blockId - 102.0));
	float tallUpper = 1.0 - step(0.5, abs(blockId - 103.0));
	float tallPlants = max(tallLower, tallUpper);
	// at_midBlock points from this vertex to the centre of its block. Using the
	// centre for phase keeps every plane of a plant moving as one coherent stem.
	vec3 blockCenterWorld = worldPosition + at_midBlock.xyz / 64.0;
	float swayPhase = blockCenterWorld.x * 0.17 + blockCenterWorld.z * 0.13 + frameTimeCounter * 0.92;
	// `at_midBlock` describes the offset from this vertex to its block centre.
	// It stays valid when vertex Y itself lands exactly on an integer height.
	float vertexHeight = clamp(0.5 - at_midBlock.y / 64.0, 0.0, 1.0);
	float shortBend = smoothstep(0.02, 0.96, vertexHeight);
	// Lower top and upper bottom both evaluate to 0.5, so their displacement is
	// identical at the seam. The upper half then continues bending toward 1.0.
	float tallHeight = vertexHeight + tallUpper;
	float tallBend = smoothstep(0.01, 0.99, tallHeight * 0.5);
	float leafAmplitude = leaves * mix(0.012, 0.032, shortBend) * float(WIND);
	float plantAmplitude = (shortPlants * shortBend * 0.090
		+ tallPlants * tallBend * 0.130) * float(WIND);
	vec2 sway = vec2(sin(swayPhase), cos(swayPhase * 0.83)) * (leafAmplitude + plantAmplitude);
	vertex.xz += sway;

	gl_Position = gl_ProjectionMatrix * gl_ModelViewMatrix * vertex;
	noiseTransformScenePosition(gl_Position, vec2(viewWidth, viewHeight), frameCounter);
	texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
	lmcoord = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
	glcolor = gl_Color;
	normal = normalize(gl_NormalMatrix * gl_Normal);
	vec4 viewVertex = gl_ModelViewMatrix * vertex;
	playerPosition = (gbufferModelViewInverse * viewVertex).xyz;
	viewPosition = viewVertex.xyz;
}
