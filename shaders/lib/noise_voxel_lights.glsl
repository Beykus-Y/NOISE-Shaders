// NOISE Voxel Lighting 1.0 — 64^3 camera-centered 3D Light Propagation Volume.
// Shared light registry, coordinate transforms, and LPV propagation helpers.
#ifndef NOISE_VOXEL_LIGHTS_GLSL
#define NOISE_VOXEL_LIGHTS_GLSL

#include "/lib/noise_options.glsl"

const int NOISE_VOXEL_SIZE = 64;
const float NOISE_VOXEL_SIZE_F = 64.0;
const int NOISE_VOXEL_HALF = 32;

ivec3 noiseVoxelOrigin(vec3 camPos) {
	return ivec3(floor(camPos)) - ivec3(NOISE_VOXEL_HALF);
}

vec3 noiseVoxelWorldToUvw(vec3 worldPos, vec3 camPos) {
	ivec3 origin = noiseVoxelOrigin(camPos);
	return (worldPos - vec3(origin)) / NOISE_VOXEL_SIZE_F;
}

// Smoothly fades voxel lighting inside the 64^3 cube before reaching the edge.
float noiseVoxelGridMask(vec3 playerPos, vec3 camPos) {
	vec3 worldPos = playerPos + camPos;
	vec3 center = vec3(noiseVoxelOrigin(camPos)) + vec3(float(NOISE_VOXEL_HALF) + 0.5);
	vec3 d = abs(worldPos - center);
	float boxDist = max(d.x, max(d.y, d.z));
	return 1.0 - smoothstep(23.0, 30.0, boxDist);
}

bool noiseIsVoxelLightId(int blockId) {
	return (blockId >= 110 && blockId <= 113) || (blockId >= 140 && blockId <= 158);
}

bool noiseIsNonSolidLightId(int blockId) {
	return blockId == 110 || blockId == 111 || blockId == 145 ||
		blockId == 149 || (blockId >= 153 && blockId <= 157);
}

// Extensible colored light registry: returns linear RGB radiance for each ID.
vec3 noiseVoxelLightEmission(int blockId) {
	if (blockId == 110) return vec3(1.00, 0.56, 0.20) * 1.25; // Torch / Lantern / Fire / Campfire
	if (blockId == 111) return vec3(0.22, 0.74, 1.00) * 1.05; // Soul Torch / Soul Lantern / Soul Fire
	if (blockId == 112) return vec3(1.00, 0.78, 0.34) * 1.35; // Glowstone
	if (blockId == 113) return vec3(1.00, 0.34, 0.06) * 1.35; // Lava
	if (blockId == 140) return vec3(0.58, 0.88, 1.00) * 1.25; // Sea Lantern
	if (blockId == 141) return vec3(1.00, 0.58, 0.24) * 1.25; // Shroomlight
	if (blockId == 142) return vec3(1.00, 0.84, 0.44) * 1.30; // Ochre Froglight
	if (blockId == 143) return vec3(0.36, 0.96, 0.52) * 1.30; // Verdant Froglight
	if (blockId == 144) return vec3(0.86, 0.56, 1.00) * 1.30; // Pearlescent Froglight
	if (blockId == 145) return vec3(1.00, 0.14, 0.08) * 0.85; // Redstone Torch
	if (blockId == 146) return vec3(1.00, 0.68, 0.30) * 1.30; // Lit Redstone Lamp
	if (blockId == 147) return vec3(0.95, 0.24, 0.04) * 0.65; // Magma Block
	if (blockId == 148) return vec3(0.58, 0.20, 0.95) * 0.85; // Crying Obsidian / Respawn Anchor
	if (blockId == 149) return vec3(0.92, 0.86, 1.00) * 1.15; // End Rod
	if (blockId == 150) return vec3(0.45, 0.95, 1.00) * 1.35; // Beacon / Conduit
	if (blockId == 151) return vec3(1.00, 0.54, 0.14) * 1.15; // Jack o'Lantern
	if (blockId == 152) return vec3(1.00, 0.62, 0.24) * 1.10; // Lit Copper Bulb
	if (blockId == 153) return vec3(1.00, 0.64, 0.28) * 0.80; // Warm Candles
	if (blockId == 154) return vec3(1.00, 0.22, 0.18) * 0.80; // Red / Pink Candles
	if (blockId == 155) return vec3(0.28, 0.65, 1.00) * 0.80; // Blue / Cyan Candles
	if (blockId == 156) return vec3(0.38, 0.95, 0.42) * 0.80; // Green / Lime Candles
	if (blockId == 157) return vec3(0.82, 0.36, 1.00) * 0.80; // Purple / Magenta Candles
	if (blockId == 158) return vec3(1.00, 0.48, 0.14) * 1.05; // Lit Furnace / Blast Furnace / Smoker
	return vec3(0.0);
}

vec3 noiseVoxelPropagateStep(
	usampler3D geoTex,
	sampler3D srcLightTex,
	ivec3 coord,
	ivec3 shiftOffset,
	bool applyShift
) {
	uint packed = texelFetch(geoTex, coord, 0).r;
	bool isOpaque = (packed & 1u) != 0u;
	int lightId = int(packed >> 8u);
	vec3 emitted = lightId > 0 ? noiseVoxelLightEmission(lightId) : vec3(0.0);

	if (isOpaque && lightId == 0) {
		return vec3(0.0);
	}

	const ivec3 dirs[6] = ivec3[6](
		ivec3( 1, 0, 0), ivec3(-1, 0, 0),
		ivec3( 0, 1, 0), ivec3( 0,-1, 0),
		ivec3( 0, 0, 1), ivec3( 0, 0,-1)
	);

	vec3 maxNeighbor = vec3(0.0);
	vec3 sumNeighbor = vec3(0.0);
	float openCount = 0.0;

	for (int i = 0; i < 6; ++i) {
		ivec3 nCoord = coord + dirs[i];
		if (any(lessThan(nCoord, ivec3(0))) || any(greaterThanEqual(nCoord, ivec3(NOISE_VOXEL_SIZE)))) {
			continue;
		}
		ivec3 srcCoord = applyShift ? (nCoord + shiftOffset) : nCoord;
		if (any(lessThan(srcCoord, ivec3(0))) || any(greaterThanEqual(srcCoord, ivec3(NOISE_VOXEL_SIZE)))) {
			continue;
		}
		vec3 nLight = max(texelFetch(srcLightTex, srcCoord, 0).rgb, vec3(0.0));
		maxNeighbor = max(maxNeighbor, nLight);
		sumNeighbor += nLight;
		openCount += 1.0;
	}

	vec3 avgNeighbor = openCount > 0.0 ? (sumNeighbor / openCount) : vec3(0.0);
	// Blend max-channel reach with isotropic neighbor average to avoid Manhattan
	// diamond artifacts while preserving crisp falloff around corners.
	vec3 propagated = mix(maxNeighbor, avgNeighbor, 0.25) * 0.895;
	return max(propagated, emitted);
}

#endif