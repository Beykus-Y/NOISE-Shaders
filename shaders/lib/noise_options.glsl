// Iris shader-pack options. Profiles in shaders.properties select these values.
#ifndef NOISE_OPTIONS_GLSL
#define NOISE_OPTIONS_GLSL

#define SHADOW_SAMPLES 12 // [0 4 8 12 16 24 32]
#define SHADOW_SOFTNESS 1.00 // [0.65 1.00 1.35]
#define FOG_QUALITY 2 // [0 1 2]
#define REFLECTIONS 1 // [0 1 2]
#define VOLUMETRICS 2 // [0 1 2 3 4]
#define VOXEL_VOLUMETRICS 1 // [0 1]
#define VOLUMETRIC_TEMPORAL 1 // [0 1]
#define FOG_DENSITY 1.00 // [0.50 0.75 1.00 1.25 1.50]
#define LIGHT_SCATTERING 1.00 // [0.50 0.75 1.00 1.25 1.50]
#define VOLUMETRIC_ANISOTROPY 0.58 // [0.35 0.48 0.58 0.68 0.78]
#define CAVE_FOG 1.00 // [0.50 0.75 1.00 1.25 1.50]
#define CLOUD_QUALITY 2 // [0 1 2 3]
#define CLOUD_RESOLUTION 0 // [0 1]
#define BLOOM 1 // [0 1]
#define BLOOM_RESOLUTION 0 // [0 1]
#define AO 2 // [0 1 2]
#define CONTACT_SHADOWS 1 // [0 1]
#define SSGI 2 // [0 1 2 3]
#define SSGI_STRENGTH 1.00 // [0.50 0.75 1.00 1.25 1.50]
#define VOXEL_LIGHTING 2 // [0 1 2 3]
#define VOXEL_LIGHT_STRENGTH 1.00 // [0.50 0.75 1.00 1.25 1.50]
#define HAND_LIGHT 2 // [0 1 2]
#define HAND_LIGHT_STRENGTH 1.00 // [0.50 0.75 1.00 1.25 1.50]
#define HAND_LIGHT_RANGE 12.0 // [8.0 10.0 12.0 15.0 18.0]
#define HAND_LIGHT_SHADOWS 1 // [0 1]
#define DEBUG_VIEW 0 // [0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17]
#define WAVES 1 // [0 1]
#define WIND 1 // [0 1]
#define VIGNETTE 0 // [0 1]
#define EYE_ADAPTATION 1 // [0 1]
#define CAVE_BRIGHTNESS 0.72 // [0.55 0.65 0.72 0.85 1.00]
#define EMISSIVE_MATERIALS 1 // [0 1]
#define EMISSIVE_STRENGTH 0.50 // [0.25 0.50 0.75 1.00 1.25]

// Post-processing. FXAA is the inexpensive fallback. Temporal resolve uses
// reprojection and persistent colour/depth history without projection jitter;
// when upscaling, resolve runs at scene resolution before final reconstruction.
#define AA_MODE 2 // [0 1 2]
#define TEMPORAL_FRAMES 8 // [1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16]
#define UPSCALE_MODE 0 // [0 1]
#define RENDER_SCALE 1.00 // [0.50 0.59 0.67 0.77 0.85 1.00]
#define UPSCALE_QUALITY 0 // [0 1]
#define FSR_SHARPNESS 1.00 // [0.00 0.25 0.50 0.75 1.00 1.25 1.50 2.00]

#endif
