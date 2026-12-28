#define ENTITY_TILE_UNIFORM
#define SURFACE_LOAD_QUAD_DERIVATIVES
#ifndef REDUCED
#define SURFACE_LOAD_ENABLE_WIND
#endif // REDUCED
#ifndef REDUCED
#define SVT_FEEDBACK // GG: not in the reduced pass: the object pass draws the same pixels after it and writes the same feedback
#endif // REDUCED
#define TEXTURE_SLOT_NONUNIFORM
#include "globals.hlsli"
#include "ShaderInterop_Renderer.h"
#include "raytracingHF.hlsli"
#include "surfaceHF.hlsli"
#include "shadingHF.hlsli"
#include "ggTerrainWetHF.hlsli" // GG: the wet ground's response (#286)

struct VisibilityPushConstants
{
	uint global_tile_offset;
};
PUSHCONSTANT(push, VisibilityPushConstants);

StructuredBuffer<VisibilityTile> binned_tiles : register(t0);

RWTexture2D<float4> output : register(u0);
RWTexture2D<float2> output_normal : register(u1);
RWTexture2D<float> output_roughness : register(u2);
RWTexture2D<uint4> output_payload_0 : register(u3);
RWTexture2D<uint4> output_payload_1 : register(u4);

// GG (#308): a surface's normal as the surface pass leaves it: a raw 0 means none was written (GameGuru's trees), and it is also what a
// wall facing +Z encodes to, so that one is written a hair off
half2 gg_written_normal(half3 N)
{
	const half2 e = encode_oct(N);
	return all(abs(e) < 0.001) ? half2(0.002, 0.002) : e;
}

[numthreads(VISIBILITY_BLOCKSIZE, VISIBILITY_BLOCKSIZE, 1)]
void main(uint Gid : SV_GroupID, uint groupIndex : SV_GroupIndex)
{
	const uint tile_offset = push.global_tile_offset + Gid.x;
	VisibilityTile tile = binned_tiles[tile_offset];
	const uint2 GTid = remap_lane_8x8(groupIndex);
	const uint2 pixel = unpack_pixel(tile.visibility_tile_id) * VISIBILITY_BLOCKSIZE + GTid;

	const float2 uv = ((float2)pixel + 0.5) * GetCamera().internal_resolution_rcp;
	RayDesc ray = CreateCameraRay(pixel);
	float3 rayDirection_quad_x = QuadReadAcrossX(ray.Direction);
	float3 rayDirection_quad_y = QuadReadAcrossY(ray.Direction);

	[branch] if (!tile.check_thread_valid(groupIndex)) return; // only return after QuadRead operations!

	uint primitiveID = texture_primitiveID[pixel];
	PrimitiveID prim;
	prim.init();
	prim.unpack(primitiveID);

	Surface surface;
	surface.init();
	surface.pixel = pixel.xy;
	surface.screenUV = uv;

	[branch]
	if (!surface.load(prim, ray.Origin, ray.Direction, rayDirection_quad_x, rayDirection_quad_y, tile.entity_flat_tile_index))
	{
		return;
	}

#ifdef INTERIORMAPPING
	surface.baseColor.rgb += surface.emissiveColor;
	surface.baseColor *= InteriorMapping(surface.P, surface.N, surface.V, surface.material, surface.inst);
#endif // INTERIORMAPPING

#if defined(UNLIT) || defined(INTERIORMAPPING)
	half4 color = surface.baseColor;
	ApplyFog(surface.hit_depth, surface.V, color);
	output[pixel] = color;
	return;
#endif // UNLIT || INTERIORMAPPING

	// Write out sampleable attributes for post processing into textures:
	// GG (#298): a roof or pavement wet from the rain, as the object shader draws it, so SSR traces the wet surface (its rings left
	// out, as the wet ground's outside the puddles)
	float3 gg_baseN = surface.N;
	float gg_base_roughness = surface.roughness;
	[branch]
	if (((GetFrame().gg_rain_rings.y > 0 && GetFrame().gg_rain_rings.w > 0) || GetFrame().gg_wet_patch_count > 0) && !surface.material.IsGGTerrain() && !surface.IsWeaponShadow())
	{
		const float3 gg_Ngeo = normalize(surface.facenormal);
		const GGWetSpill gg_spill = GGWetPatchTop(surface.P, gg_Ngeo);
		const float gg_film = max(GetFrame().gg_rain_rings.w > 0 ? GGRainTopFilm(surface.P, gg_Ngeo) * saturate(GetFrame().gg_rain_rings.y) : 0, gg_spill.wet);
		[branch]
		if (gg_film > 0)
		{
			float gg_dark;
			gg_base_roughness = lerp(gg_base_roughness, GGRainTopRoughness(gg_base_roughness, gg_dark), 0.85 * gg_film);
			gg_baseN = normalize(lerp(gg_baseN, gg_Ngeo, gg_film * 0.5 * (1 - GetScene().terrain.gg_puddle_look.x)));
			gg_base_roughness = lerp(gg_base_roughness, 0.02, gg_spill.pool);
			gg_baseN = normalize(lerp(gg_baseN, gg_Ngeo, gg_spill.pool));
		}
	}
#ifdef CLEARCOAT
	// Clearcoat must write out the top layer's normal and roughness to match the specs:
	// GG: where the coat covers the surface (a material's coat over half), the base's elsewhere. GameGuru's terrain takes the
	// clear coat permutation while wet (#286) with its water coat worked out per pixel by the object shader alone, so here
	// its factor is the material's 0: the coat's untouched 0 roughness written for every ground pixel made SSR, the AO and
	// SSGI read the whole ground as a mirror (the wet road milky at night, 2026-12-11 _2150_wetcoat_)
	// The terrain's water coat is worked out here as in the object shader, so SSR traces the water where it lies (#286)
	float gg_coat = surface.clearcoat.factor;
	float gg_coat_roughness = surface.clearcoat.roughness;
	float3 gg_coat_N = surface.clearcoat.N;
	[branch]
	if (surface.material.IsGGTerrain())
	{
		const float gg_wr = GetScene().terrain.gg_wet_coat > 0 ? GGTerrainWetResponse(surface.P).x : 0;
		gg_coat = gg_wr;
		// the film as the object shader draws it (#257): at least gg_puddle_look.y rough, gg_puddle_look.x of the bumps kept
		gg_coat_roughness = max(GetScene().terrain.gg_wet_coat, GetScene().terrain.gg_puddle_look.y);
		gg_coat_N = normalize(lerp(normalize(surface.facenormal), surface.N, GetScene().terrain.gg_puddle_look.x));
		// #257: a puddle in the coat, as the object shader draws it, so SSR traces the water with its rings
		const float gg_pd = GGTerrainPuddle(surface.P, surface.facenormal, gg_wr);
		[branch]
		if (gg_pd > 0)
		{
			gg_coat = max(gg_coat, gg_pd);
			gg_coat_roughness = lerp(gg_coat_roughness, 0.02, gg_pd);
			gg_coat_N = normalize(lerp(gg_coat_N, GGTerrainPuddleNormal(surface.P, surface.facenormal, GetFrame().time), gg_pd));
		}
		// and the water standing in a wet patch (SetWetPatch)
		float3 gg_poolN;
		const float gg_pool = GGWetPatchPool(surface.P, surface.facenormal, gg_wr, GetFrame().time, gg_poolN);
		[branch]
		if (gg_pool > gg_pd)
		{
			gg_coat = max(gg_coat, gg_pool);
			gg_coat_roughness = lerp(gg_coat_roughness, 0.02, gg_pool);
			gg_coat_N = normalize(lerp(gg_coat_N, gg_poolN, gg_pool));
		}
	}
	[branch]
	if (gg_coat > 0.5)
	{
		output_normal[pixel] = gg_written_normal(gg_coat_N);
		output_roughness[pixel] = gg_coat_roughness;
	}
	else
	{
		output_normal[pixel] = gg_written_normal(gg_baseN);
		output_roughness[pixel] = gg_base_roughness;
	}
#else
	output_normal[pixel] = gg_written_normal(gg_baseN);
	output_roughness[pixel] = gg_base_roughness;
#endif // CLEARCOAT


#ifndef REDUCED
	// Pack primary payload for shading:
	uint4 payload_0;
	payload_0.x = pack_rgba(float4(ApplySRGBCurve_Fast(surface.albedo), surface.occlusion));
	payload_0.y = pack_rgba(float4(ApplySRGBCurve_Fast(surface.f0), surface.roughness));
	payload_0.z = pack_half2(encode_oct(surface.N));
	payload_0.w = Pack_R11G11B10_FLOAT(surface.emissiveColor);
	output_payload_0[pixel] = payload_0;


	// Pack secondary payload (surface parameters that are varying per shader type):

#ifdef ANISOTROPIC
	output_payload_1[pixel].xy = pack_half4(surface.T);
#endif // ANISOTROPIC

#ifdef PLANARREFLECTION
	output_payload_1[pixel].x = pack_half2(surface.bumpColor.rg);
#endif

#ifdef SHEEN
	output_payload_1[pixel].x = pack_rgba(float4(surface.sheen.color, surface.sheen.roughness));
#endif // SHEEN

#ifdef CLEARCOAT
	output_payload_1[pixel].y = pack_half2(encode_oct(surface.clearcoat.N));
	output_payload_1[pixel].z = pack_rgba(float4(surface.clearcoat.roughness, 0, 0, 0));
#endif // CLEARCOAT

#endif // REDUCED
}
