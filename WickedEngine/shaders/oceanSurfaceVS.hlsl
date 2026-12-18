#include "globals.hlsli"
#include "oceanSurfaceHF.hlsli"

Texture2D<float4> texture_displacementmap : register(t0);
Texture2D<float> texture_shoreheightmap : register(t2); // GG: Ocean::SetShoreHeightMap
Texture2D<float4> texture_displacementmap_prev : register(t3); // GG: last frame's displacement (the map itself when gg_ocean_wavemotion is off)

// GG: a point of the screen grid unprojected onto the water's plane, as main does it
float3 gg_gridplane(float2 grid, float2 dim)
{
	float2 clip = uv_to_clipspace(grid / float2(dim - 1)) * max(1, xOceanSurfaceDisplacementTolerance);
	float4 unprojNEAR = mul(GetCamera().inverse_view_projection, float4(clip, 1, 1));
	unprojNEAR.xyz /= unprojNEAR.w;
	float4 unprojFAR = mul(GetCamera().inverse_view_projection, float4(clip, 0, 1));
	unprojFAR.xyz /= unprojFAR.w;
	return intersectPlaneClampInfinite(unprojNEAR.xyz, normalize(unprojNEAR.xyz - unprojFAR.xyz), float3(0, 1, 0), xOceanWaterHeight);
}

PSIn main(uint vertexID : SV_VertexID)
{
	PSIn Out;
	
	float2 dim = xOceanScreenSpaceParams.xy;
	float2 invdim = xOceanScreenSpaceParams.zw;
	uint2 grid_coord = unflatten2D(vertexID, dim.xy);
	
	// Assemble screen space grid:
	Out.pos = float4(grid_coord / float2(dim - 1), 1, 1);
	Out.pos.xy = uv_to_clipspace(Out.pos.xy);
	float4 originalpos = Out.pos;
	Out.pos.xy *= max(1, xOceanSurfaceDisplacementTolerance); // extrude screen space grid to tolerate displacement

	// Perform ray tracing of screen grid and plane surface to unproject to world space:
	float4 unprojNEAR = mul(GetCamera().inverse_view_projection, float4(Out.pos.xy, 1, 1));
	unprojNEAR.xyz /= unprojNEAR.w;
	float4 unprojFAR = mul(GetCamera().inverse_view_projection, float4(Out.pos.xy, 0, 1));
	unprojFAR.xyz /= unprojFAR.w;
	const float3 d = normalize(unprojNEAR.xyz - unprojFAR.xyz);
	const float3 o = unprojNEAR.xyz;

	float3 worldPos = intersectPlaneClampInfinite(o, d, float3(0, 1, 0), xOceanWaterHeight);
	
	float2 uv = worldPos.xz * xOceanPatchSizeRecip;
	Out.gg_wavemove = 0;
	if (grid_coord.x > 0 && grid_coord.x < dim.x - 1 && grid_coord.y > 0 && grid_coord.y < dim.y - 1) // don't displace the side edges, to avoid holes
	{
		// GG: the wave heights read at the mip whose texel is this grid point's spacing on the water, plus xOceanGeomLodBias: a
		// turning camera slides the screen grid over the waves, and waves finer than the grid flickered through the surface
		// ("flies through its simulation", the user, 2026-12-03); their detail stays in the pixel shader's gradients
		float gg_lod = 0;
		[branch]
		if (xOceanGeomLodBias >= 0)
		{
			const float3 gg_px = gg_gridplane(float2(grid_coord) + float2(1, 0), dim);
			const float3 gg_py = gg_gridplane(float2(grid_coord) + float2(0, 1), dim);
			const float gg_spacing = max(length(gg_px - worldPos), length(gg_py - worldPos));
			const float gg_texels = gg_spacing * xOceanPatchSizeRecip * (0.5 / xOceanMapHalfTexel);
			gg_lod = max(0, log2(max(gg_texels, 0.0001)) + xOceanGeomLodBias);
		}

		// Displace surface:
		float3 displacement = texture_displacementmap.SampleLevel(sampler_linear_wrap, uv, gg_lod).xzy * OCEAN_M_TO_UNITS;
		float3 gg_displacement_prev = texture_displacementmap_prev.SampleLevel(sampler_linear_wrap, uv, gg_lod).xzy * OCEAN_M_TO_UNITS;
		float dist = length(worldPos - GetCamera().position);
		displacement *= saturate(1 - saturate(dist / GetCamera().z_far - 0.8) * 5.0); // fade will be on edge and inwards 20%
		// GG: and with distance in metres, as DX11's Wicked fades them (gone by 400 m): further out the projected grid is too
		// coarse for a wave's height, which lifted the far water over low ground
		displacement *= 1 - saturate(dist * 0.0025 / OCEAN_M_TO_UNITS);
		float gg_fade = saturate(1 - saturate(dist / GetCamera().z_far - 0.8) * 5.0) * (1 - saturate(dist * 0.0025 / OCEAN_M_TO_UNITS));

		// GG: waves fade out as the water gets shallow and stay flat over land (Ocean::SetShoreHeightMap)
		float gg_shore_l = 1;
		[branch]
		if (xOceanShoreMap.z > 0)
		{
			float2 shoreUV = (worldPos.xz - xOceanShoreMap.xy) / xOceanShoreMap.z;
			if (all(shoreUV >= 0) && all(shoreUV <= 1))
			{
				float terrainHeight = texture_shoreheightmap.SampleLevel(sampler_linear_clamp, shoreUV, 0);
				const float gg_shore = smoothstep(0, xOceanShoreMap.w, xOceanWaterHeight - terrainHeight);
				displacement *= gg_shore;
				gg_fade *= gg_shore;
				gg_shore_l = gg_shore;
			}
		}
		// GG (#296): the local wave layer round the camera: the sea's own waves eased where it is calmed, its height added;
		// last frame's height read from last frame's square for the motion
		float gg_lprev = 0;
		[branch]
		if (xOceanLocalIdx.x >= 0)
		{
			const float2 gg_luv = (worldPos.xz - xOceanLocal.xy) * xOceanLocal.z;
			if (all(gg_luv > 0) && all(gg_luv < 1))
			{
				const float gg_edge = saturate(min(min(gg_luv.x, gg_luv.y), min(1 - gg_luv.x, 1 - gg_luv.y)) * xOceanLocalShape.w);
				const float4 gg_ls = bindless_textures[descriptor_index(xOceanLocalIdx.x)].SampleLevel(sampler_linear_clamp, gg_luv, 0);
				const float gg_calm = 1 - xOceanLocalShape.y * gg_ls.z * gg_edge;
				displacement *= gg_calm;
				gg_displacement_prev *= gg_calm;
				displacement.y += gg_ls.x * gg_edge * gg_shore_l;
			}
			if (xOceanLocalIdx.y >= 0)
			{
				const float2 gg_puv = (worldPos.xz - xOceanLocalPrev.xy) * xOceanLocalPrev.z;
				if (all(gg_puv > 0) && all(gg_puv < 1))
				{
					const float gg_pedge = saturate(min(min(gg_puv.x, gg_puv.y), min(1 - gg_puv.x, 1 - gg_puv.y)) * xOceanLocalShape.w);
					gg_lprev = bindless_textures[descriptor_index(xOceanLocalIdx.y)].SampleLevel(sampler_linear_clamp, gg_puv, 0).x * gg_pedge * gg_shore_l;
				}
			}
		}
		worldPos += displacement;
		Out.gg_wavemove = gg_displacement_prev * gg_fade - displacement;
		Out.gg_wavemove.y += gg_lprev;
	}

	// Reproject displaced surface and output:
	Out.pos = mul(GetCamera().view_projection, float4(worldPos, 1));
	Out.uv = uv;

	return Out;
}
