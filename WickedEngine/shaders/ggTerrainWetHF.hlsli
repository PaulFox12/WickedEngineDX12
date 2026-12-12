#ifndef GG_TERRAIN_WET_HF
#define GG_TERRAIN_WET_HF
#include "globals.hlsli"

// GGMAX: GameGuru's wet ground (SetTerrainWetness) at a point of the terrain, as its DX11 terrain did: by the paint map's
// value (the four nearest cells blended), how much glossier and how much darker its painted texture gets (the table in
// gg_wet_buffer) times how wet the ground is; 0 inside the dry boxes and while dry. Shared by the object shader (the wet
// look) and the surface pass (#286: the water coat's normal and roughness for SSR, the AO and SSGI)
inline float2 GGTerrainWetResponse(float3 P)
{
	const ShaderTerrain gg_t = GetScene().terrain;
	if (gg_t.gg_wetness <= 0 || gg_t.gg_wet_buffer < 0 || gg_t.gg_paintmap < 0)
		return 0;
	ByteAddressBuffer gg_wet = bindless_buffers[descriptor_index(gg_t.gg_wet_buffer)];
	float gg_amount = gg_t.gg_wetness;
	for (uint gg_b = 0; gg_b < gg_t.gg_dry_boxes; gg_b++)
	{
		const float3 gg_min = asfloat(gg_wet.Load3((66 + gg_b * 6) * 4));
		const float3 gg_max = asfloat(gg_wet.Load3((66 + gg_b * 6 + 3) * 4));
		if (all(P >= gg_min) && all(P <= gg_max))
			gg_amount = 0;
	}
	[branch]
	if (gg_amount <= 0)
		return 0;
	Texture2D<float> gg_paint = bindless_textures_float[descriptor_index(gg_t.gg_paintmap)];
	const float2 gg_p = (P.xz * gg_t.gg_map_scale + 0.5) * gg_t.gg_map_resolution - 0.5;
	const int2 gg_cell = (int2)floor(gg_p);
	const float2 gg_f = gg_p - gg_cell;
	float2 gg_r[4];
	[unroll]
	for (uint gg_i = 0; gg_i < 4; gg_i++)
	{
		const int2 gg_c = clamp(gg_cell + int2(gg_i & 1, gg_i >> 1), 0, (int)gg_t.gg_map_resolution - 1);
		const uint gg_m = min((uint)(gg_paint.Load(int3(gg_c, 0)) * 255 + 0.5), 32u);
		gg_r[gg_i] = asfloat(gg_wet.Load2(gg_m * 8));
	}
	return lerp(lerp(gg_r[0], gg_r[1], gg_f.x), lerp(gg_r[2], gg_r[3], gg_f.x), gg_f.y) * gg_amount;
}

#endif // GG_TERRAIN_WET_HF
