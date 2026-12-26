#ifndef GG_TERRAIN_WET_HF
#define GG_TERRAIN_WET_HF
#include "globals.hlsli"

// GGMAX: puddles (#257, Lua SetTerrainPuddles): standing water in patches where the ground is flat and its texture takes water
// (the wet table's gloss over about 0.3: roads, paths, mud; grass and rock not), more of it the wetter the ground. The patches
// are two octaves of value noise over the world, cut at a level that falls as the ground soaks; an integer hash, as world
// coordinates run past 100,000 and a sine hash bands there. wetGloss: GGTerrainWetResponse's x (the gloss times the wetness)
inline float gg_puddle_hash(int2 c)
{
	uint h = (uint)c.x * 0x8da6b343u ^ (uint)c.y * 0xd8163841u;
	h ^= h >> 13;
	h *= 0x5bd1e995u;
	h ^= h >> 15;
	return (h & 0xFFFFFFu) / 16777215.0;
}
inline float gg_puddle_noise(float2 q)
{
	const float2 i = floor(q);
	float2 f = q - i;
	f = f * f * (3 - 2 * f);
	const int2 c = (int2)i;
	return lerp(lerp(gg_puddle_hash(c), gg_puddle_hash(c + int2(1, 0)), f.x), lerp(gg_puddle_hash(c + int2(0, 1)), gg_puddle_hash(c + int2(1, 1)), f.x), f.y);
}
// GGMAX: how far the ground at P lies under the ground gg_hollow_radius round it (a hollow, over 0) or over it (a hump, under
// 0), as a step of the puddles' noise: from the finest of GameGuru's height rings that holds the place and all round it, so a
// crater, a dip in a road or sculpted ruts count as they are now; 0 past the rings fine enough to tell, and on level ground
inline float GGTerrainHollow(float3 P)
{
	const ShaderTerrain gg_t = GetScene().terrain;
	[branch]
	if (gg_t.gg_hollow_rings < 0 || gg_t.gg_hollow <= 0)
		return 0;
	Texture2DArray gg_tex = bindless_textures2DArray[descriptor_index(gg_t.gg_hollow_rings)];
	float gg_res, gg_res_h, gg_slices;
	gg_tex.GetDimensions(gg_res, gg_res_h, gg_slices);
	const float gg_r = gg_t.gg_hollow_radius;
	float gg_step = gg_t.gg_ring_seg0;
	for (uint gg_i = 0; gg_i < gg_t.gg_ring_count && gg_step <= gg_r * 0.75; ++gg_i, gg_step *= 2)
	{
		const float4 gg_pair = gg_t.gg_ring_centers[gg_i >> 1];
		const float2 gg_c = (gg_i & 1) ? gg_pair.zw : gg_pair.xy;
		const float gg_half = gg_res * 0.5 * gg_step;
		const float gg_tx = (P.x - (gg_c.x - gg_half)) / gg_step;
		const float gg_tz = (P.z - (gg_c.y - gg_half)) / gg_step;
		const float gg_margin = gg_r / gg_step + 3;
		if (gg_tx < gg_margin || gg_tx > gg_res - gg_margin || gg_tz < gg_margin || gg_tz > gg_res - gg_margin)
			continue;
		const float2 gg_uv = float2(gg_tx + 0.5, gg_res - gg_tz + 0.5) / gg_res;
		const float gg_d = gg_r / (gg_step * gg_res);
		float gg_round = gg_tex.SampleLevel(sampler_linear_clamp, float3(gg_uv + float2(gg_d, 0), gg_i), 0).r;
		gg_round += gg_tex.SampleLevel(sampler_linear_clamp, float3(gg_uv + float2(0.5, 0.866) * gg_d, gg_i), 0).r;
		gg_round += gg_tex.SampleLevel(sampler_linear_clamp, float3(gg_uv + float2(-0.5, 0.866) * gg_d, gg_i), 0).r;
		gg_round += gg_tex.SampleLevel(sampler_linear_clamp, float3(gg_uv - float2(gg_d, 0), gg_i), 0).r;
		gg_round += gg_tex.SampleLevel(sampler_linear_clamp, float3(gg_uv + float2(-0.5, -0.866) * gg_d, gg_i), 0).r;
		gg_round += gg_tex.SampleLevel(sampler_linear_clamp, float3(gg_uv + float2(0.5, -0.866) * gg_d, gg_i), 0).r;
		const float gg_here = gg_tex.SampleLevel(sampler_linear_clamp, float3(gg_uv, gg_i), 0).r;
		return clamp((gg_round / 6 - gg_here) * gg_t.gg_hollow, -0.45, 0.45);
	}
	return 0;
}
// GGMAX: the puddles' noise at P, two octaves at SetTerrainPuddles' scale, more in a hollow and less on a hump: high where
// water stands longest
inline float GGTerrainPatchNoise(float3 P)
{
	const float2 gg_q = P.xz * GetScene().terrain.gg_puddle.y;
	return saturate(gg_puddle_noise(gg_q) * 0.65 + gg_puddle_noise(gg_q * 2.7 + 17.3) * 0.35 + GGTerrainHollow(P));
}
// GGMAX: the ground drying in patches (Lua SetTerrainDryPatches, the puddles' w): the wetness at a spot of noise n while the
// ground as a whole is at wetness w. The noise's middle (0.25 to 0.75, nearly all of it) is spread over the drying: a spot is
// fully wet until the drying reaches it and dry a quarter of the drying later, so all is wet at w 1 and dry at w 0, and the
// highest noise (where the puddles stand) dries last
inline float GGTerrainPatchWet(float n, float w)
{
	const float gg_soft = 0.25;
	const float gg_rank = saturate((n - 0.25) * 2);
	return saturate((gg_rank + gg_soft - (1 - w) * (1 + gg_soft)) / gg_soft);
}

// GG: the wet patches (Lua SetWetPatch: a burst hydrant's water on dry ground) at P, the wettest: round with a ragged edge,
// spreading from the middle as the amount rises and drawing back to it as it falls, the edge's noise leaving the last of it in
// spots; within its height of the ground it was given (times reach), fading out over as much again. pool: water standing in it,
// in patches toward the middle; drops: water still falling on it
struct GGWetSpill
{
	float wet;
	float pool;
	float drops;
};
inline GGWetSpill GGWetPatchAt(float3 P, float reach)
{
	GGWetSpill gg_s;
	gg_s.wet = 0;
	gg_s.pool = 0;
	gg_s.drops = 0;
	const uint gg_count = min(GetFrame().gg_wet_patch_count, 8u);
	for (uint gg_i = 0; gg_i < gg_count; gg_i++)
	{
		const float4 gg_at = GetFrame().gg_wet_patch_at[gg_i];
		const float3 gg_look = GetFrame().gg_wet_patch_look[gg_i].xyz;
		const float gg_d = length(P.xz - gg_at.xz) * gg_at.w;
		const float gg_h = saturate(2 - abs(P.y - gg_at.y) * gg_look.y / reach);
		[branch]
		if (gg_d < 1.25 && gg_h > 0)
		{
			const float2 gg_q = P.xz / 90.0;
			const float gg_n = gg_puddle_noise(gg_q) * 0.55 + gg_puddle_noise(gg_q * 2.7 + 17.3) * 0.3 + gg_puddle_noise(gg_q * 8.3 + 5.1) * 0.15;
			const float gg_in = 1 - gg_d + (gg_n - 0.5) * 0.5 - (1 - gg_look.x) * 1.12;
			const float gg_wet = smoothstep(0.0, 0.06, gg_in) * gg_h;
			[branch]
			if (gg_wet > gg_s.wet)
			{
				gg_s.wet = gg_wet;
				const float gg_m = gg_puddle_noise(P.xz / 55.0 + 31.7) * 0.7 + gg_puddle_noise(P.xz / 21.0 + 7.9) * 0.3;
				gg_s.pool = smoothstep(0.55, 0.59, gg_m + min(gg_in, 0.6) * 0.3) * smoothstep(0.15, 0.22, gg_in) * gg_h;
				gg_s.drops = gg_look.z;
			}
		}
	}
	return gg_s;
}
inline float GGWetPatch(float3 P, float reach)
{
	return GetFrame().gg_wet_patch_count > 0 ? GGWetPatchAt(P, reach).wet : 0;
}
// how much darker than the rain's a patch leaves the ground: water lying on it, against dry ground round it (not once the rain
// has wetted that too)
inline float GGWetPatchDark(float wet)
{
	return 1 + wet * (1 - saturate(GetScene().terrain.gg_wetness));
}

// GGMAX: GameGuru's wet ground (SetTerrainWetness) at a point of the terrain, as its DX11 terrain did: by the paint map's
// value (the four nearest cells blended), how much glossier and how much darker its painted texture gets (the table in
// gg_wet_buffer) times how wet the ground is; 0 inside the dry boxes and while dry. Shared by the object shader (the wet
// look) and the surface pass (#286: the water coat's normal and roughness for SSR, the AO and SSGI)
inline float2 GGTerrainWetResponse(float3 P)
{
	const ShaderTerrain gg_t = GetScene().terrain;
	const float gg_patch = GGWetPatch(P, 3); // GG: water spilt here (SetWetPatch), whatever the rain and the dry boxes say
	if ((gg_t.gg_wetness <= 0 && gg_patch <= 0) || gg_t.gg_wet_buffer < 0 || gg_t.gg_paintmap < 0)
		return 0;
	ByteAddressBuffer gg_wet = bindless_buffers[descriptor_index(gg_t.gg_wet_buffer)];
	float gg_amount = gg_t.gg_wetness;
	[branch]
	if (gg_t.gg_puddle.w > 0)
		gg_amount = lerp(gg_amount, GGTerrainPatchWet(GGTerrainPatchNoise(P), gg_t.gg_wetness), gg_t.gg_puddle.w);
	for (uint gg_b = 0; gg_b < gg_t.gg_dry_boxes; gg_b++)
	{
		const float3 gg_min = asfloat(gg_wet.Load3((66 + gg_b * 6) * 4));
		const float3 gg_max = asfloat(gg_wet.Load3((66 + gg_b * 6 + 3) * 4));
		if (all(P >= gg_min) && all(P <= gg_max))
			gg_amount = 0;
	}
	gg_amount = max(gg_amount, gg_patch);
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
	float2 gg_resp = lerp(lerp(gg_r[0], gg_r[1], gg_f.x), lerp(gg_r[2], gg_r[3], gg_f.x), gg_f.y) * gg_amount;
	[branch]
	if (gg_patch > 0)
		gg_resp.y = min(gg_resp.y * GGWetPatchDark(gg_patch), max(gg_resp.y, 0.6));
	return gg_resp;
}

// gg_damp: the damp ring round a puddle (gg_puddle_look.w wide in the noise's units), 0 inside it and on dry ground
inline float GGTerrainPuddle(float3 P, float3 Ngeo, float wetGloss, out float gg_damp)
{
	const ShaderTerrain gg_t = GetScene().terrain;
	gg_damp = 0;
	[branch]
	if (gg_t.gg_puddle.x <= 0 || gg_t.gg_wetness <= 0 || wetGloss <= 0)
		return 0;
	const float gg_n = GGTerrainPatchNoise(P);
	// the ground's wetness here (the drying's patches), so the texture's own gloss comes out of wetGloss: does it take water
	const float gg_here = lerp(gg_t.gg_wetness, GGTerrainPatchWet(gg_n, gg_t.gg_wetness), gg_t.gg_puddle.w);
	const float gg_take = smoothstep(0.25, 0.45, wetGloss / max(gg_here, 0.0001));
	const float gg_flat = smoothstep(0.97, 0.995, normalize(Ngeo).y);
	// evenly, the puddles cover more as the ground soaks (none under a quarter wet); in patches, as many as when soaked until
	// the drying reaches them, then shrinking inside the ground still wet, the last going at wetness 0
	const float gg_cover = gg_t.gg_puddle.x * smoothstep(0.25, 1.0, gg_t.gg_wetness);
	const float gg_level_even = gg_cover > 0 ? max(0.30, 0.80 - 0.22 * gg_cover) : 2;
	const float gg_level_patch = max(max(0.30, 0.80 - 0.22 * gg_t.gg_puddle.x), 0.29 + 0.66 * (1 - gg_t.gg_wetness));
	const float gg_level = lerp(gg_level_even, gg_level_patch, gg_t.gg_puddle.w);
	[branch]
	if (gg_take * gg_flat <= 0 || gg_level >= 1)
		return 0;
	const float gg_pd = smoothstep(gg_level, gg_level + 0.03, gg_n) * gg_take * gg_flat;
	const float gg_ring = gg_t.gg_puddle_look.w;
	if (gg_ring > 0)
		gg_damp = smoothstep(gg_level - gg_ring, gg_level, gg_n) * gg_take * gg_flat * (1 - gg_pd);
	return gg_pd;
}
inline float GGTerrainPuddle(float3 P, float3 Ngeo, float wetGloss)
{
	float gg_damp;
	return GGTerrainPuddle(P, Ngeo, wetGloss, gg_damp);
}
// the rain's rings (#257, #298): a drop a cell (gg_cell units) about a second apart, each a ring spreading and fading, the drop
// put somewhere new in its cell each time (a cell skipped at random when density is under 1); the rings' slope as a gradient,
// and w the strongest ring's weight at P (0 outside every ring)
inline float2 GGRainRingSlope(float2 gg_xz, float time, float gg_cell, float density, out float w)
{
	const int2 gg_c0 = (int2)floor(gg_xz / gg_cell);
	float2 gg_g = 0;
	w = 0;
	[unroll]
	for (int gg_j = -1; gg_j <= 1; gg_j++)
	{
		[unroll]
		for (int gg_i = -1; gg_i <= 1; gg_i++)
		{
			const int2 gg_c = gg_c0 + int2(gg_i, gg_j);
			const float gg_h3 = gg_puddle_hash(gg_c + int2(113, 7));
			const float gg_tc = time * (0.8 + 0.5 * gg_h3) + gg_h3;
			const int gg_cyc = (int)floor(gg_tc);
			const float gg_age = gg_tc - gg_cyc;
			const int2 gg_k = gg_c + int2(gg_cyc * 131, gg_cyc * 197);
			const float gg_on = gg_puddle_hash(gg_k + int2(59, 211)) <= density ? 1.0 : 0.0;
			const float2 gg_centre = (float2(gg_c) + float2(gg_puddle_hash(gg_k), gg_puddle_hash(gg_k + int2(37, 91)))) * gg_cell;
			const float2 gg_d = gg_xz - gg_centre;
			const float gg_dl = length(gg_d);
			const float gg_x = gg_dl - gg_age * gg_cell * 1.2;
			const float gg_w = gg_on * saturate(1 - abs(gg_x) / 3.0) * (1 - gg_age);
			gg_g += (gg_dl > 0.01 ? gg_d / gg_dl : 0) * cos(gg_x * 2.1) * gg_w;
			w = max(w, gg_w);
		}
	}
	return gg_g;
}
// a puddle's rings: the normal tilted by the rings' slope, flat (Ngeo) where there are none
inline float3 GGTerrainPuddleNormal(float3 P, float3 Ngeo, float time)
{
	const float gg_strength = GetScene().terrain.gg_puddle.z;
	float3 gg_N = normalize(Ngeo);
	[branch]
	if (gg_strength <= 0)
		return gg_N;
	float gg_w;
	const float2 gg_g = GGRainRingSlope(P.xz, time, 14.0, 1.0, gg_w) * 0.35 * gg_strength;
	return normalize(gg_N + float3(-gg_g.x, 0, -gg_g.y));
}
// #298: the rain's rings anywhere wet (outside the puddles, and on tops open to the sky): the normal tilted by strength k
// and w the ring's weight here, times k (the water film the ring is: smoother than round it)
inline float3 GGRainRingNormal(float3 P, float3 Ngeo, float time, float k, float density, out float w)
{
	const float2 gg_g = GGRainRingSlope(P.xz, time, 14.0, density, w) * 0.35 * k;
	w = saturate(w * k);
	return normalize(normalize(Ngeo) + float3(-gg_g.x, 0, -gg_g.y));
}

// GG (#298): #284's sky map (FrameCB gg_rain_skymap_index, -1 none) read for the rain's rings: the highest top at the four
// corners of p's texel, lowest of them (covered) or as they are (the top itself)
inline float GGRainSkyMapAt(float2 xz)
{
	const float2 uv = (xz - GetFrame().gg_rain_skymap.xy) * GetFrame().gg_rain_skymap.z;
	return bindless_textures_float[descriptor_index(GetFrame().gg_rain_skymap_index)].SampleLevel(sampler_point_clamp, uv, 0) * GetFrame().gg_rain_skyheight.y + GetFrame().gg_rain_skyheight.x;
}
// the share of the rain kept off p by something over it (a deck, a roof, a tree's crown in the map): 0 open, 1 covered; 0
// without the map
inline float GGRainCovered(float3 p)
{
	[branch]
	if (GetFrame().gg_rain_skymap_index < 0)
		return 0;
	const float texel = GetFrame().gg_rain_skyheight.z;
	const float margin = GetFrame().gg_rain_skyheight.w;
	float low = 1e30;
	[unroll]
	for (uint k = 0; k < 4; k++)
		low = min(low, GGRainSkyMapAt(p.xz + float2((k & 1) ? texel : -texel, (k & 2) ? texel : -texel)));
	return saturate((low - p.y - margin) / margin);
}
// a top open to the rain: p lies on the highest surface the map holds over it (within the margin: a roof, a pavement on the
// terrain), so nothing loose, moving or under cover takes rings (a car's roof, a soldier, the gun stand well over the map's
// height there); 0 without the map
inline float GGRainTopOpen(float3 p)
{
	[branch]
	if (GetFrame().gg_rain_skymap_index < 0)
		return 0;
	const float margin = GetFrame().gg_rain_skyheight.w;
	const float h = GGRainSkyMapAt(p.xz);
	return saturate(2 - abs(p.y - h) / margin);
}

// #298: how open to the rain a surface other than the terrain is (a roof, a pavement): facing up and lying on the highest
// surface the sky map holds there, while the ground is wet; 0 none
inline float GGRainTopFilm(float3 P, float3 Ngeo)
{
	[branch]
	if (GetFrame().gg_rain_rings.y <= 0 || GetScene().terrain.gg_wetness <= 0 || Ngeo.y <= 0.8)
		return 0;
	return saturate(GetScene().terrain.gg_wetness) * saturate((Ngeo.y - 0.8) * 10) * GGRainTopOpen(P);
}
// how the rain leaves such a surface, by its own roughness: a smooth one (tile, metal, polished stone) carries a glossy film
// (gg_puddle_look.y, as the road's), a rough one (stone, concrete) soaks it up, darker with a dull sheen, never rougher than it
// is dry. gg_rain_rings.w 0: every one glossy whatever its own (as first built)
inline float GGRainTopRoughness(float own, out float dark)
{
	const float gg_gloss = max(0.08, GetScene().terrain.gg_puddle_look.y);
	dark = 0.3;
	[branch]
	if (GetFrame().gg_rain_rings.w <= 0)
		return gg_gloss;
	const float gg_soak = smoothstep(0.25, 0.75, own);
	dark = lerp(0.2, 0.4, gg_soak);
	return min(own, lerp(gg_gloss, 0.45, gg_soak));
}

// the water standing in the patches on the terrain, where it is flat and its texture takes water, as the puddles (wetGloss:
// GGTerrainWetResponse's x), with the drops still falling on it in its normal
inline float GGWetPatchPool(float3 P, float3 Ngeo, float wetGloss, float time, out float3 N)
{
	N = normalize(Ngeo);
	[branch]
	if (GetFrame().gg_wet_patch_count == 0)
		return 0;
	const GGWetSpill gg_s = GGWetPatchAt(P, 3);
	const float gg_pd = gg_s.pool * smoothstep(0.25, 0.45, wetGloss / max(gg_s.wet, 0.0001)) * smoothstep(0.97, 0.995, N.y);
	[branch]
	if (gg_pd > 0 && gg_s.drops > 0)
	{
		float gg_w;
		N = GGRainRingNormal(P, Ngeo, time, gg_s.drops, 1, gg_w);
	}
	return gg_pd;
}
// the patches on a surface other than the terrain (a pavement, a road's fill), facing up
inline GGWetSpill GGWetPatchTop(float3 P, float3 Ngeo)
{
	GGWetSpill gg_s = (GGWetSpill)0;
	[branch]
	if (GetFrame().gg_wet_patch_count > 0 && Ngeo.y > 0.8)
	{
		gg_s = GGWetPatchAt(P, 1);
		const float gg_up = saturate((Ngeo.y - 0.8) * 10);
		gg_s.wet *= gg_up;
		gg_s.pool *= gg_up;
	}
	return gg_s;
}

#endif // GG_TERRAIN_WET_HF
