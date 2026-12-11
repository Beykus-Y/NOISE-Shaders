// Shared-memory halo-tiled LPV propagation step for shadowcomp*.csh.
// Workgroup 8x8x4 (256 threads) cooperatively loads a 10x10x6 tile (600 vec3s)
// into on-chip shared memory, cutting global 3D texture fetches by ~2.56x.
#ifndef NOISE_VOXEL_LPV_PASS_GLSL
#define NOISE_VOXEL_LPV_PASS_GLSL

shared vec3 noiseVoxelTile[10][10][6];

vec3 noiseVoxelPropagateTiled(
	usampler3D geoTex,
	sampler3D srcLightTex,
	ivec3 coord,
	ivec3 shiftOffset
) {
	ivec3 wgBase = ivec3(gl_WorkGroupID.xyz) * ivec3(8, 8, 4);
	uint tid = gl_LocalInvocationIndex;
	for (uint idx = tid; idx < 600u; idx += 256u) {
		int lz = int(idx / 100u);
		int rem = int(idx - uint(lz) * 100u);
		int ly = rem / 10;
		int lx = rem - ly * 10;
		ivec3 sampleCoord = wgBase + ivec3(lx - 1, ly - 1, lz - 1) + shiftOffset;
		if (all(greaterThanEqual(sampleCoord, ivec3(0))) &&
			all(lessThan(sampleCoord, ivec3(NOISE_VOXEL_SIZE)))) {
			noiseVoxelTile[lx][ly][lz] = max(texelFetch(srcLightTex, sampleCoord, 0).rgb, vec3(0.0));
		} else {
			noiseVoxelTile[lx][ly][lz] = vec3(0.0);
		}
	}
	barrier();

	uint packed = texelFetch(geoTex, coord, 0).r;
	bool isOpaque = (packed & 1u) != 0u;
	int lightId = int(packed >> 8u);
	vec3 emitted = lightId > 0 ? noiseVoxelLightEmission(lightId) : vec3(0.0);
	if (isOpaque && lightId == 0) {
		return vec3(0.0);
	}

	ivec3 l = ivec3(gl_LocalInvocationID.xyz) + ivec3(1);
	vec3 nPX = noiseVoxelTile[l.x + 1][l.y][l.z];
	vec3 nNX = noiseVoxelTile[l.x - 1][l.y][l.z];
	vec3 nPY = noiseVoxelTile[l.x][l.y + 1][l.z];
	vec3 nNY = noiseVoxelTile[l.x][l.y - 1][l.z];
	vec3 nPZ = noiseVoxelTile[l.x][l.y][l.z + 1];
	vec3 nNZ = noiseVoxelTile[l.x][l.y][l.z - 1];

	vec3 maxNeighbor = max(max(max(nPX, nNX), max(nPY, nNY)), max(nPZ, nNZ));
	vec3 sumNeighbor = nPX + nNX + nPY + nNY + nPZ + nNZ;
	float openCount =
		float(coord.x + 1 < NOISE_VOXEL_SIZE) + float(coord.x > 0) +
		float(coord.y + 1 < NOISE_VOXEL_SIZE) + float(coord.y > 0) +
		float(coord.z + 1 < NOISE_VOXEL_SIZE) + float(coord.z > 0);
	vec3 avgNeighbor = openCount > 0.0 ? (sumNeighbor / openCount) : vec3(0.0);
	vec3 propagated = mix(maxNeighbor, avgNeighbor, 0.25) * 0.895;
	return max(propagated, emitted);
}

#endif
