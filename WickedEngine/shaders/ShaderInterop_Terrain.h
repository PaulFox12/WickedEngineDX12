#ifndef WI_SHADERINTEROP_TERRAIN_H
#define WI_SHADERINTEROP_TERRAIN_H
#include "ShaderInterop.h"
#include "ShaderInterop_Renderer.h"

// GGMAX: GameGuru's fine sculpted ground (#294) lies on a chunk in tiles, this many a side
#define GG_TERRAIN_FINE_SIDE 6

struct ShaderTerrainChunk
{
	int heightmap;
	uint materialID;
	// GGMAX: the drawn fine tiles on the chunk, for a model blended into the ground (ggTerrainBlendHF.hlsli): their cells a
	// side (0 no tiles), and each one's vertex positions (a descriptor, ~0 no tile there), x first
	uint gg_fine_cells;
	uint gg_fine[GG_TERRAIN_FINE_SIDE * GG_TERRAIN_FINE_SIDE];

	void init()
	{
		heightmap = -1;
		materialID = 0;
		gg_fine_cells = 0;
	}
};
struct alignas(16) ShaderTerrain
{
	float3 center_chunk_pos;
	float chunk_size;

	int chunk_buffer;
	int chunk_buffer_range;
	float min_height;
	float max_height;

	// GGMAX: GameGuru's wet ground (SetTerrainWetness), on the chunks (SHADERMATERIAL_OPTION_BIT_GG_TERRAIN): its paint map,
	// world x and z to the map's uv (uv = world * scale + 0.5), how wet (0 dry), and a buffer of a float2 per paint value
	// 0-32 (how much glossier, how much darker) followed by the dry boxes (min xyz, max xyz)
	int gg_paintmap;
	float gg_map_scale;
	uint gg_map_resolution;
	float gg_wetness;

	int gg_wet_buffer;
	uint gg_dry_boxes;
	float gg_wet_coat;	// #286: the water coat's roughness while wet, 0 off (the wetness worked into the ground itself, as before)
	float gg_wet_coat_sky;	// #286: the share of the sky map the water coat reflects (1 all; dimmed at night by Lua)

	// GGMAX: GameGuru's Steep Rock on the chunks (ggTerrainRockHF.hlsli): the rock material, how strong (0 off), the slope
	// where it starts and 1 / its width, 1 / the tile size, the edge breakup, the two-size variation, the level's bumpiness
	uint gg_rock_material;
	float gg_rock_strength;
	float gg_rock_start;
	float gg_rock_transition;

	float gg_rock_scale;
	float gg_rock_breakup;
	float gg_rock_variation;
	float gg_bumpiness;

	// GGMAX: GameGuru's height rings round the player (the 512 x 512 texture array its DX11 terrain draws from, one ring a
	// slice, the finest every gg_ring_seg0 units and each next twice that), for the terrain's tessellated chunks
	// (objectHF_tessellation.hlsli): their new vertices take the finest ring's height, so the drawn ground follows the data
	// physics and GetTerrainHeight read. -1 none; gg_tess_k sets the sub-triangle size (distance / k, not below a ring step)
	int gg_rings;
	uint gg_ring_count;
	float gg_ring_seg0;
	float gg_tess_k;

	float4 gg_ring_centers[5];	// the rings' centres, x and z, two rings to a float4

	// the view's eye, the one point every pass cuts the tessellated chunks by (the shadow passes' own cameras are the
	// lights'), so a shadow map's ground is the drawn ground, vertex for vertex
	float3 gg_tess_eye;
	float gg_tess_shadow_offset;	// the tessellated ground moved up by this in the shadow passes only (GameGuru lowers it, its bumps' acne)

	// GGMAX: puddles on the wet ground (#257, ggTerrainWetHF.hlsli GGTerrainPuddle): x how much (0 off), y 1 / the patches'
	// size, z the rain rings' strength, w the share of the drying done in patches (SetTerrainDryPatches, GGTerrainPatchWet)
	float4 gg_puddle;
	// GGMAX: the wet look (#257, harness SET_PUDDLELOOK): x the share of the ground's bumps the water film over a wet road keeps
	// (its reflections blurred and broken up, as a real wet road's; 0 a flat mirror, as before), y the film's least roughness
	// (0 the coat's own), z how much a puddle darkens the ground under it (0.55 before), w the damp ring round a puddle, in its
	// noise's units (0 none)
	float4 gg_puddle_look;
	// GGMAX: the ground's hollows holding water first (#257, GGTerrainHollow): GameGuru's height rings (gg_ring_centers, -1
	// none), how much a unit of hollow adds to the puddles' noise (0 off), and how far round the ground is compared, in units
	int gg_hollow_rings;
	float gg_hollow;
	float gg_hollow_radius;
	float gg_rock_close;	// Steep Rock close by (ggTerrainRockHF.hlsli): a face over about 60 degrees covered whole, finer detail near the eye; 0 off

	void init()
	{
		center_chunk_pos = float3(0, 0, 0);
		chunk_size = 0;
		chunk_buffer = -1;
		chunk_buffer_range = 0;
		gg_paintmap = -1;
		gg_map_scale = 0;
		gg_map_resolution = 0;
		gg_wetness = 0;
		gg_wet_buffer = -1;
		gg_dry_boxes = 0;
		gg_wet_coat = 0;
		gg_wet_coat_sky = 1;
		gg_rock_material = 0;
		gg_rock_strength = 0;
		gg_rock_start = 0;
		gg_rock_transition = 0;
		gg_rock_scale = 0;
		gg_rock_breakup = 0;
		gg_rock_variation = 0;
		gg_bumpiness = 1;
		gg_rings = -1;
		gg_ring_count = 0;
		gg_ring_seg0 = 0;
		gg_tess_k = 0;
		for (int i = 0; i < 5; ++i)
		{
			gg_ring_centers[i] = float4(0, 0, 0, 0);
		}
		gg_tess_eye = float3(0, 0, 0);
		gg_tess_shadow_offset = 0;
		gg_puddle = float4(0, 0, 0, 0);
		gg_puddle_look = float4(0, 0, 0.55, 0);
		gg_hollow_rings = -1;
		gg_hollow = 0;
		gg_hollow_radius = 0;
		gg_rock_close = 0;
	}
};

#endif // WI_SHADERINTEROP_TERRAIN_H
