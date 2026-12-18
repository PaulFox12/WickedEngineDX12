#ifndef WI_SHADERINTEROP_GGFROXEL_H
#define WI_SHADERINTEROP_GGFROXEL_H
#include "ShaderInterop.h"

// GG (#263, 2026-12-18): the froxel fog. A grid over the view, one froxel to GG_FROXEL_TILE x GG_FROXEL_TILE render pixels
// and GG_FROXEL_SLICES slices exponential in view depth: the light the fog and a near haze scatter toward the eye in each
// (ggFroxelScatterCS), summed front to back (ggFroxelIntegrateCS) and laid over the scene at each pixel's own depth
// (ggFroxelApplyPS). Its constants go in a constant buffer at the misc slot, so no push constant is used
static const uint GG_FROXEL_TILE = 14;
static const uint GG_FROXEL_SLICES = 64;
static const uint GG_FROXEL_BLOCKSIZE = 8;

// froxel_flags
static const uint GG_FROXEL_FLAG_SUN = 1u << 0;		// the sun lights the grid
static const uint GG_FROXEL_FLAG_HEIGHT = 1u << 1;	// the haze thins with height as the height fog does
static const uint GG_FROXEL_FLAG_TAIL = 1u << 2;	// past the range, the fog's own scattering up to the pixel, unshadowed
static const uint GG_FROXEL_FLAG_OCEAN = 1u << 3;	// the ocean traced as a plane (it is not in the depth)
static const uint GG_FROXEL_FLAG_DEBUG = 1u << 4;	// the density drawn as grey, unlit
static const uint GG_FROXEL_FLAG_TEMPORAL = 1u << 5;	// a jittered sample blended with the last frame's grid, reprojected

CBUFFER(GGFroxelCB, CBSLOT_RENDERER_MISC)
{
	uint3	froxel_grid;		// froxels across, down and deep
	uint	froxel_flags;

	float	froxel_z_near;		// the first slice's far edge, view depth in units
	float	froxel_z_range;		// the last slice's far edge
	float	froxel_log_ratio_rcp;	// 1 / ln(range / near)
	float	froxel_medium;		// the near haze's density per 1,000 units, the sun's boost included

	float	froxel_g;			// the phase's anisotropy (Henyey-Greenstein)
	float	froxel_intensity;
	float	froxel_albedo;
	float	froxel_tail;

	uint	froxel_taps;		// shadow taps a froxel, 1 or 4
	uint	froxel_sun;			// the sun's index among the directional lights
	float	froxel_fog_scale;	// the fog's own density's share in the grid (1 as the fog has it)
	float	froxel_blend;		// the new frame's share over the history (1 none kept)

	float3	froxel_jitter;		// this frame's sample offset in a froxel, -0.5 to 0.5 across, down and deep
	uint	froxel_history;		// the history volume holds a frame this grid can reproject (0 after a resize or a cut)
};

#endif // WI_SHADERINTEROP_GGFROXEL_H
