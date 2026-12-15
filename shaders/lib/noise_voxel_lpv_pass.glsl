// Shared-memory halo-tiled LPV propagation step for shadowcomp*.csh.
// 256 interior cells + six faces. Edges and corners never enter the stencil.
#ifndef NOISE_VOXEL_LPV_PASS_GLSL
#define NOISE_VOXEL_LPV_PASS_GLSL

shared vec3 noiseVoxelTile[600];

vec3 noiseLoadCell(sampler3D src, ivec3 cell, ivec3 shift) {
	ivec3 prev = cell + shift;
	if (any(lessThan(min(cell, prev), ivec3(0))) ||
					any(greaterThanEqual(max(cell, prev), ivec3(NOISE_VOXEL_SIZE)))) return vec3(0.0);
	return max(texelFetch(src, prev, 0).rgb, vec3(0.0));
}

vec3 noiseVoxelPropagateTiled(
	usampler3D geoTex,
	sampler3D srcLightTex,
	ivec3 coord,
	ivec3 shiftOffset
) {
	ivec3 l = ivec3(gl_LocalInvocationID.xyz);
	int index = 111 + l.x + 10 * l.y + 100 * l.z;
	noiseVoxelTile[index] = noiseLoadCell(srcLightTex, coord, shiftOffset);
	// Every lane also loads one halo cell. The first 128 cover Z, then Y and X.
	int tid = int(gl_LocalInvocationIndex);
	ivec3 h;
	if (tid < 128) h = ivec3(tid & 7, (tid >> 3) & 7, tid < 64 ? -1 : 4);
	else if (tid < 192) h = ivec3(tid & 7, tid < 160 ? -1 : 8, (tid >> 3) & 3);
	else h = ivec3(tid < 224 ? -1 : 8, tid & 7, (tid >> 3) & 3);
	noiseVoxelTile[111 + h.x + 10 * h.y + 100 * h.z] =
		noiseLoadCell(srcLightTex, coord - l + h, shiftOffset);
	barrier();

	uint voxelBits = texelFetch(geoTex, coord, 0).r;
	bool isOpaque = (voxelBits & 1u) != 0u;
	int lightId = int(voxelBits >> 8u);
	vec3 emitted = lightId > 0 ? noiseVoxelLightEmission(lightId) : vec3(0.0);
	if (isOpaque && lightId == 0) {
		return vec3(0.0);
	}

	vec3 nPX = noiseVoxelTile[index + 1];
	vec3 nNX = noiseVoxelTile[index - 1];
	vec3 nPY = noiseVoxelTile[index + 10];
	vec3 nNY = noiseVoxelTile[index - 10];
	vec3 nPZ = noiseVoxelTile[index + 100];
	vec3 nNZ = noiseVoxelTile[index - 100];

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
