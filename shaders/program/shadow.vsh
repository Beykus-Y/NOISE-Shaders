
#if VOXEL_LIGHTING > 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
#extension GL_ARB_shader_image_load_store : enable
#endif

out vec2 texcoord;
out vec4 glcolor;

uniform mat4 shadowModelViewInverse;
uniform vec3 cameraPosition;
uniform float frameTimeCounter;

in vec2 mc_Entity;
in vec4 at_midBlock;

#include "/lib/noise_options.glsl"
#include "/lib/noise_shadow_space.glsl"
#include "/lib/noise_voxel_lights.glsl"

#if VOXEL_LIGHTING > 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
layout(rgba8) writeonly uniform image3D noise_voxel_geo_img;
#endif

void main() {
	vec4 vertex = gl_Vertex;
	#if VOXEL_LIGHTING > 0 && defined IRIS_FEATURE_COMPUTE_SHADERS && defined IRIS_FEATURE_CUSTOM_IMAGES
	vec3 voxPlayerPos = (shadowModelViewInverse * gl_ModelViewMatrix * vertex).xyz;
	vec3 voxWorldPos = voxPlayerPos + cameraPosition;
	ivec3 blockCoord = ivec3(floor(voxWorldPos + at_midBlock.xyz / 64.0));
	ivec3 voxelCoord = blockCoord - noiseVoxelOrigin(cameraPosition);
	if (all(greaterThanEqual(voxelCoord, ivec3(0))) &&
		all(lessThan(voxelCoord, ivec3(NOISE_VOXEL_SIZE)))) {
		int voxBlockId = int(floor(mc_Entity.x + 0.5));
		bool isNonSolid = (voxBlockId >= 100 && voxBlockId <= 104);
		float opacity = isNonSolid ? 0.0 : 1.0;
		float lightIdNorm = noiseIsVoxelLightId(voxBlockId) ? float(voxBlockId) / 255.0 : 0.0;
		imageStore(noise_voxel_geo_img, voxelCoord, vec4(opacity, lightIdNorm, 0.0, 1.0));
	}
	#endif

	#ifdef NETHER
	texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
	glcolor = gl_Color;
	gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
	return;
	#endif
	#if WIND == 1
	vec3 playerPosition = (shadowModelViewInverse * gl_ModelViewMatrix * vertex).xyz;
	vec3 worldPosition = playerPosition + cameraPosition;
	float blockId = mc_Entity.x;
	float leaves = 1.0 - step(0.5, abs(blockId - 100.0));
	float shortPlants = 1.0 - step(0.5, abs(blockId - 101.0));
	float tallLower = 1.0 - step(0.5, abs(blockId - 102.0));
	float tallUpper = 1.0 - step(0.5, abs(blockId - 103.0));
	float tallPlants = max(tallLower, tallUpper);
	vec3 blockCenterWorld = worldPosition + at_midBlock.xyz / 64.0;
	float swayPhase = blockCenterWorld.x * 0.17 + blockCenterWorld.z * 0.13 + frameTimeCounter * 0.92;
	float vertexHeight = clamp(0.5 - at_midBlock.y / 64.0, 0.0, 1.0);
	float shortBend = smoothstep(0.02, 0.96, vertexHeight);
	float tallHeight = vertexHeight + tallUpper;
	float tallBend = smoothstep(0.01, 0.99, tallHeight * 0.5);
	float leafAmplitude = leaves * mix(0.012, 0.032, shortBend);
	float plantAmplitude = shortPlants * shortBend * 0.090
		+ tallPlants * tallBend * 0.130;
	vertex.xz += vec2(sin(swayPhase), cos(swayPhase * 0.83)) * (leafAmplitude + plantAmplitude);
	#endif

	gl_Position = gl_ProjectionMatrix * gl_ModelViewMatrix * vertex;
	float safeW = abs(gl_Position.w) > 1e-6 ? gl_Position.w : 1.0;
	vec2 shadowNdc = gl_Position.xy / safeW;
	gl_Position.xy = noiseWarpShadowPosition(shadowNdc) * gl_Position.w;
	gl_Position.z *= NOISE_SHADOW_DEPTH_SCALE;
	texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
	glcolor = gl_Color;
}
