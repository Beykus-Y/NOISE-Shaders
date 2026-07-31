// Lightweight authored material response for cave blocks. Material IDs keep
// the colour tests local to known textures, so ordinary stone never becomes
// emissive merely because it contains a similarly coloured pixel.
#ifndef NOISE_MATERIALS_GLSL
#define NOISE_MATERIALS_GLSL

float noiseMaterialBrightness(vec3 albedo) {
	return dot(max(albedo, vec3(0.0)), NOISE_LUMA);
}

float noiseRedMask(vec3 albedo) {
	float dominance = albedo.r - max(albedo.g * 1.10, albedo.b * 1.16);
	return smoothstep(0.025, 0.30, dominance)
		* smoothstep(0.08, 0.48, albedo.r);
}

float noiseCyanMask(vec3 albedo) {
	float dominance = min(albedo.g, albedo.b) - albedo.r * 0.92;
	return smoothstep(0.07, 0.34, dominance)
		* smoothstep(0.11, 0.58, max(albedo.g, albedo.b));
}

float noiseGreenMask(vec3 albedo) {
	float dominance = albedo.g - max(albedo.r, albedo.b) * 1.03;
	return smoothstep(0.035, 0.31, dominance)
		* smoothstep(0.10, 0.52, albedo.g);
}

float noiseBlueMask(vec3 albedo) {
	float dominance = albedo.b - max(albedo.r, albedo.g) * 1.04;
	return smoothstep(0.045, 0.32, dominance)
		* smoothstep(0.09, 0.50, albedo.b);
}

float noisePurpleMask(vec3 albedo) {
	float purple = min(albedo.r, albedo.b) - albedo.g * 1.02;
	return smoothstep(0.025, 0.27, purple)
		* smoothstep(0.12, 0.58, max(albedo.r, albedo.b));
}

vec3 noiseCaveMaterialEmission(
	int materialId,
	vec3 albedo,
	vec3 worldPosition,
	float frameTimeCounter
) {
	#if EMISSIVE_MATERIALS == 0
	return vec3(0.0);
	#else
	float blockPhase = dot(floor(worldPosition), vec3(0.73, 1.17, 0.49));
	float slowPulse = 0.92 + sin(frameTimeCounter * 1.35 + blockPhase) * 0.08;
	float brightness = noiseMaterialBrightness(albedo);
	float mask = 0.0;
	vec3 emission = vec3(0.0);

	if (materialId == 130) {
		mask = noiseRedMask(albedo);
		emission = vec3(2.20, 0.085, 0.018) * slowPulse;
	} else if (materialId == 131) {
		mask = noiseCyanMask(albedo);
		emission = vec3(0.055, 1.10, 2.20);
	} else if (materialId == 132) {
		mask = noiseGreenMask(albedo);
		emission = vec3(0.055, 1.85, 0.24);
	} else if (materialId == 133) {
		mask = noiseBlueMask(albedo);
		emission = vec3(0.075, 0.32, 2.05);
	} else if (materialId == 134) {
		mask = noisePurpleMask(albedo);
		emission = vec3(1.10, 0.20, 1.95) * slowPulse;
	} else if (materialId == 135) {
		// Glow lichen is already isolated by alpha testing, so a luminance mask
		// preserves its fine branches without lighting the transparent quad. Its
		// real Minecraft block light supplies the surrounding illumination; this
		// tiny lift only keeps the surface itself from looking dead.
		mask = smoothstep(0.07, 0.42, brightness);
		emission = vec3(0.08, 0.22, 0.055);
	} else if (materialId == 136) {
		float warmBerry = albedo.r - albedo.b * 0.92;
		mask = smoothstep(0.05, 0.36, warmBerry)
			* smoothstep(0.12, 0.56, max(albedo.r, albedo.g));
		emission = vec3(2.15, 0.68, 0.075) * slowPulse;
	} else if (materialId == 137) {
		mask = noiseCyanMask(albedo) * smoothstep(0.05, 0.40, brightness);
		emission = vec3(0.025, 1.05, 1.72) * slowPulse;
	}

	return emission * mask * EMISSIVE_STRENGTH;
	#endif
}

#endif
