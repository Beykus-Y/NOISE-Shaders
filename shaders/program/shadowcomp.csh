#include "/lib/noise_options.glsl"
#include "/lib/noise_voxel_lights.glsl"
#include "/lib/noise_voxel_lpv_pass.glsl"

#if VOXEL_LIGHTING > 0
const ivec3 workGroups = ivec3(8, 8, 16);
#else
const ivec3 workGroups = ivec3(1, 1, 1);
#endif
layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

uniform usampler3D noise_voxel_geo_sampler;
uniform sampler3D noise_voxel_light_b_sampler;
uniform int frameCounter;
uniform vec3 cameraPosition;
uniform vec3 previousCameraPosition;

layout(rgba16f) writeonly uniform image3D noise_voxel_light_a;

void main() {
	#if VOXEL_LIGHTING == 0
	return;
	#else
	ivec3 coord = ivec3(gl_GlobalInvocationID.xyz);
	if (any(greaterThanEqual(coord, ivec3(NOISE_VOXEL_SIZE)))) return;

	ivec3 shiftOffset = noiseVoxelOrigin(cameraPosition) - noiseVoxelOrigin(previousCameraPosition);
	if (frameCounter <= 1 || abs(shiftOffset.x) > 16 || abs(shiftOffset.y) > 16 || abs(shiftOffset.z) > 16) {
		// Reject the entire old volume while still injecting current emitters.
		shiftOffset = ivec3(NOISE_VOXEL_SIZE);
	}
	vec3 light = noiseVoxelPropagateTiled(noise_voxel_geo_sampler,
		noise_voxel_light_b_sampler, coord, shiftOffset);
	imageStore(noise_voxel_light_a, coord, vec4(light, 1.0));
	#endif
}