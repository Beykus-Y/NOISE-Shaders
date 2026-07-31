
uniform sampler2D lightmap;
uniform sampler2D gtexture;

uniform float alphaTestRef = 0.1;
uniform float rainStrength;
uniform float frameTimeCounter;
uniform vec3 cameraPosition;
uniform vec3 sunPosition;
uniform mat4 gbufferModelView;

in vec2 lmcoord;
in vec2 texcoord;
in vec4 glcolor;
in vec3 playerPosition;
in vec3 viewPosition;

#include "/lib/noise_common.glsl"

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 color;

void main() {
	#if defined(NETHER) || defined(END)
	discard;
	#else
	vec3 worldPosition = playerPosition + cameraPosition;
	float distanceToCamera = length(viewPosition);

	// Keep Minecraft's precipitation mask so snow remains snow, but replace its
	// uniform curtain with independently moving, world-anchored rain columns.
	// A slow shear implies wind without making the rain rotate with the camera.
	float wind = 0.026 + sin(frameTimeCounter * 0.075) * 0.012;
	vec2 windUv = vec2(texcoord.x - texcoord.y * wind, texcoord.y);
	vec4 precipitation = texture(gtexture, windUv);

	vec2 windDirection = normalize(vec2(0.88, 0.48));
	vec2 advectedWorld = worldPosition.xz - windDirection * frameTimeCounter * 1.35;
	vec2 rainCell = floor(advectedWorld * 1.28);
	float columnSeed = noiseHash(rainCell);
	float detailSeed = noiseHash(rainCell * 1.73 + 19.41);

	// Light rain is sparse. A storm fills the same space with many unequal
	// columns instead of increasing every vanilla streak to equal opacity.
	float densityThreshold = mix(0.68, 0.34, rainStrength);
	float columnPresence = smoothstep(densityThreshold - 0.12, densityThreshold + 0.10, columnSeed);
	float fallingPhase = fract(worldPosition.y * mix(0.075, 0.115, detailSeed)
		+ frameTimeCounter * mix(1.25, 2.05, detailSeed) + columnSeed * 7.31);
	float dropSegment = smoothstep(0.02, 0.13, fallingPhase)
		* (1.0 - smoothstep(mix(0.58, 0.82, detailSeed), 0.98, fallingPhase));
	float irregularOpacity = mix(0.18, 1.0, columnPresence)
		* mix(0.62, 1.0, dropSegment);

	// A restrained second frequency exists mainly in the near field. It breaks
	// up repeated vanilla sheets and gives fast individual drops close to the
	// camera while leaving the middle distance readable.
	vec2 nearUv = windUv * vec2(1.61, 0.83)
		+ vec2(detailSeed * 0.37, frameTimeCounter * 0.035);
	float nearMask = texture(gtexture, nearUv).a;
	float nearField = (1.0 - smoothstep(5.0, 17.0, distanceToCamera))
		* smoothstep(0.28, 0.92, detailSeed);
	float precipitationAlpha = precipitation.a * irregularOpacity;
	precipitationAlpha += nearMask * nearField * mix(0.08, 0.24, rainStrength);

	// Fade the edge of Minecraft's weather volume into the existing rainy fog.
	// This prevents a visible cylindrical wall when the player looks outward.
	precipitationAlpha *= 1.0 - smoothstep(18.0, 30.0, distanceToCamera);
	precipitationAlpha *= glcolor.a * mix(0.62, 0.94, rainStrength);
	if (precipitationAlpha < alphaTestRef * 0.32) {
		discard;
	}

	// Most drops borrow a dim blue-grey from the sky. Only precipitation close
	// to actual block light picks up the warm islands characteristic of NOISE.
	float daylight = noiseDaylight(sunPosition, gbufferModelView);
	float nightFactor = noiseNight(daylight);
	float localLight = noiseLocalLight(lmcoord);
	vec3 lightmapColor = texture(lightmap, lmcoord).rgb;
	float textureLuminance = dot(precipitation.rgb, NOISE_LUMA);
	vec3 coldRain = mix(vec3(0.30, 0.38, 0.48), vec3(0.54, 0.65, 0.75), daylight);
	vec3 warmRain = vec3(1.04, 0.72, 0.42);
	float warmCatch = pow(localLight, 2.1) * mix(0.32, 0.78, nightFactor);
	vec3 rainColor = mix(coldRain, warmRain, warmCatch);
	float motivatedLight = mix(0.42, 0.88, lmcoord.y) + localLight * mix(0.16, 0.62, nightFactor);
	rainColor *= mix(vec3(0.84), max(lightmapColor, vec3(0.18)), 0.34);
	rainColor *= motivatedLight * mix(0.72, 1.05, textureLuminance);

	// Nearby streaks may briefly catch more light, but never become a white
	// screen-space overlay. Distant rain stays darker and merges into the fog.
	float nearHighlight = nearField * dropSegment * mix(0.05, 0.20, localLight + lmcoord.y * daylight);
	color = vec4(rainColor * glcolor.rgb * (1.0 + nearHighlight), precipitationAlpha);
	#endif
}
