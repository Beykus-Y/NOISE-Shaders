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
uniform sampler3D noise_voxel_light_a_sampler;

layout(rgba16f) writeonly uniform image3D noise_voxel_light_b;

void main() {
	#if VOXEL_LIGHTING == 0
	return;
	#else
	ivec3 coord = ivec3(gl_GlobalInvocationID.xyz);
	if (any(greaterThanEqual(coord, ivec3(NOISE_VOXEL_SIZE)))) return;

	vec3 light = noiseVoxelPropagateTiled(noise_voxel_geo_sampler,
		noise_voxel_light_a_sampler, coord, ivec3(0));
	imageStore(noise_voxel_light_b, coord, vec4(light, 1.0));
	#endif
}