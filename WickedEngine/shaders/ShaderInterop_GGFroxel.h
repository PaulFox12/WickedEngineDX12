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
static const uint GG_FROXEL_FLAG_LIGHTS = 1u << 6;	// point and spot lights light the grid (stage 2)
static const uint GG_FROXEL_FLAG_VOLUMES = 1u << 7;	// local volumes add density (stage 2)
static const uint GG_FROXEL_FLAG_LIGHTS_FOG = 1u << 8;	// the lights scatter from the fog and haze too, not the volumes alone
static const uint GG_FROXEL_FLAG_SMOOTH = 1u << 9;	// the grid laid over the scene through a cubic B-spline across its columns

// stage 2: the lights and volumes a frame takes, at most
static const uint GG_FROXEL_MAX_LIGHTS = 32;
static const uint GG_FROXEL_MAX_VOLUMES = 64;

// a local volume (#263 stage 2): an ellipsoid of density, its middle given from the eye (made on the CPU each frame, so no
// precision is lost 100,000 units out), thinning to nothing over its outer soft share; it scatters the lights by its tint,
// and the sky's ambient by its ambient share
struct GGFroxelVolume
{
	float3	centre;		// from the eye
	float	radius;		// across
	float3	tint;		// the light it scatters, 0-1 a channel
	float	height;		// half its height (the radius for a sphere)
	float	density;	// per 1,000 units at its middle
	float	soft;		// the share of its reach over which it thins to its edge
	float	ambient;	// the share of the sky's ambient it scatters
	float	billow;		// the share of its density broken into drifting billows (0 smooth)
};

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

	// stage 2: the lists, in this frame's upload memory read through the bindless buffers (descriptor and byte offset): the
	// lights each a uint (1 in the top bit for a spot light, else a point light; below, its place among its type's lights),
	// the volumes each a GGFroxelVolume
	uint	froxel_light_count;
	uint	froxel_volume_count;
	float	froxel_light_boost;	// the lights' scattering against the sun's
	float	froxel_ambient;		// the volumes' share of the sky's ambient, over their own

	int		froxel_lights_buffer;
	uint	froxel_lights_offset;
	int		froxel_volumes_buffer;
	uint	froxel_volumes_offset;
};

#endif // WI_SHADERINTEROP_GGFROXEL_H
