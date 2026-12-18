#ifndef GG_FROXEL_FOG_HF
#define GG_FROXEL_FOG_HF
#include "globals.hlsli"
#include "ShaderInterop_GGFroxel.h"

// GG (#263): the froxel grid's shared parts. A slice's edge s (1..slices) lies at view depth n x (R / n)^(s / slices), edge 0
// at the eye; texel s holds what was gathered up to edge s + 1. Positions are formed from the eye and a ray scaled so its
// view depth grows one a unit, never from the absolute inverse matrices (a pixel's worth lost 100,000 units out)

inline float ggFroxelEdgeZ(float s)
{
	return s <= 0 ? 0 : froxel_z_near * exp(s / (float)froxel_grid.z / froxel_log_ratio_rcp);
}

// a view depth's place in edges, continuous (1 at the first slice's far edge)
inline float ggFroxelEdgeOf(float z)
{
	return froxel_grid.z * log(max(z, froxel_z_near) / froxel_z_near) * froxel_log_ratio_rcp;
}

// the ray from the eye through a screen point, its view depth growing one a unit
inline float3 ggFroxelRay(float2 uv)
{
	const float3 d = normalize(GetCamera().frustum_corners.screen_to_farplane(uv) - GetCamera().frustum_corners.screen_to_nearplane(uv));
	return d / max(dot(d, GetCamera().forward), 1e-4);
}

// the height fog's thinning above its layer (fogHF.hlsli's GetFogAmount, as a density): 1 under the layer
inline float ggFroxelHeight(float y)
{
	if ((GetFrame().options & OPTION_BIT_HEIGHT_FOG) == 0)
		return 1;
	ShaderFog fog = GetWeather().fog;
	if (y <= fog.height_start)
		return 1;
	const float above = GetFrame().gg_fog_height_extra.x;
	const float falloff = 6.907755 / max(0.01, fog.height_end - fog.height_start);
	return above + (1 - above) * exp(-(y - fog.height_start) * falloff);
}

// the fog's own density at a point t units along the ray, per 1,000 units: none nearer than its start under DX11's curve
inline float ggFroxelFogSigma(float t, float y)
{
	ShaderFog fog = GetWeather().fog;
	float gate;
	if (GetFrame().options & OPTION_BIT_GG_DX11_FOG_CURVE)
		gate = t >= fog.start ? 1 : 0;
	else
		gate = saturate((t - fog.start) / max(fog.start, 0.001));
	return froxel_fog_scale * fog.density * 1000 * gate * ggFroxelHeight(y);
}

// the near haze's density at a height, per 1,000 units
inline float ggFroxelMediumSigma(float y)
{
	return froxel_medium * ((froxel_flags & GG_FROXEL_FLAG_HEIGHT) ? ggFroxelHeight(y) : 1);
}

inline float ggFroxelPhase(float cosTheta)
{
	const float g = froxel_g;
	const float g2 = g * g;
	return (1 - g2) / (4 * PI * pow(max(1 + g2 - 2 * g * cosTheta, 1e-4), 1.5));
}

// the screen point of a froxel column's centre
inline float2 ggFroxelColumnUV(uint2 column)
{
	return (column + 0.5) * GG_FROXEL_TILE * GetCamera().internal_resolution_rcp;
}

#endif // GG_FROXEL_FOG_HF
