#define TRANSPARENT_SHADOWMAP_SECONDARY_DEPTH_CHECK // as the sun's volumetric light: no depth test of its own
#define DISABLE_SOFT_SHADOWMAP
#include "volumetricLightHF.hlsli"
#include "volumetricCloudsHF.hlsli"
#include "ggFroxelFogHF.hlsli"

// GG (#263): each froxel's light scattered toward the eye and its density (with the temporal reuse, at a jittered place and
// blended with the last frame's grid reprojected). At its centre: the fog's own density (past its
// start, thinned with height as the height fog) and the near haze's; the sun through its cascades (one shadow tap, or four
// spread over the froxel), its colour through the sky and the phase toward the eye. rgb the light a unit of depth gives
// (per 1,000 units), a the whole density (per 1,000 units); the integration takes the haze's own share again from the height

RWTexture3D<float4> output : register(u0);
Texture3D<float4> input_history : register(t0); // the last frame's grid (GG_FROXEL_FLAG_TEMPORAL)

[numthreads(GG_FROXEL_BLOCKSIZE, GG_FROXEL_BLOCKSIZE, 1)]
void main(uint3 DTid : SV_DispatchThreadID)
{
	if (any(DTid >= froxel_grid))
		return;

	// with the temporal reuse the sample is jittered inside the froxel, a new place each frame, and the history taken at the
	// froxel's centre as the last frame saw it
	const bool temporal = (froxel_flags & GG_FROXEL_FLAG_TEMPORAL) != 0;
	const float3 jitter = temporal ? froxel_jitter : 0;
	const float2 uv = (DTid.xy + 0.5 + jitter.xy) * GG_FROXEL_TILE * GetCamera().internal_resolution_rcp;
	const float3 ray = ggFroxelRay(uv);
	const float rayLength = length(ray);
	const float z0 = ggFroxelEdgeZ(DTid.z);
	const float z1 = ggFroxelEdgeZ(DTid.z + 1);
	const float zc = ggFroxelEdgeZ(DTid.z + 0.5 + jitter.z);
	const float3 eye = GetCamera().position;
	const float3 P = eye + ray * zc;

	const float sigmaFog = ggFroxelFogSigma(zc * rayLength, P.y);
	const float sigmaMedium = ggFroxelMediumSigma(P.y);
	const float sigma = sigmaFog + sigmaMedium;

	float3 light = 0;
	[branch]
	if ((froxel_flags & GG_FROXEL_FLAG_SUN) && sigma > 0)
	{
		ShaderEntity sun = load_entity(directional_lights().first_item() + froxel_sun);
		const float3 L = sun.GetDirection();

		// the shadow at the froxel's centre, or at four points spread over it (a quarter of the way in from each corner, front
		// and back alternating), averaged
		const uint taps = froxel_taps >= 4 ? 4 : 1;
		const float2 tapUV[4] = { float2(-0.25, -0.25), float2(0.25, -0.25), float2(-0.25, 0.25), float2(0.25, 0.25) };
		const float tapZ[4] = { -0.25, 0.25, 0.25, -0.25 };
		half3 shadow = 0;
		for (uint k = 0; k < taps; ++k)
		{
			float3 Q = P;
			if (taps > 1)
			{
				const float2 quv = uv + tapUV[k] * GG_FROXEL_TILE * GetCamera().internal_resolution_rcp;
				Q = eye + ggFroxelRay(quv) * (zc + tapZ[k] * (z1 - z0));
			}
			half3 tap = 1;
			for (uint cascade = 0; cascade < sun.GetShadowCascadeCount(); ++cascade)
			{
				const float3 shadow_pos = mul(load_entitymatrix(sun.GetMatrixIndex() + cascade), float4(Q, 1)).xyz; // ortho, no divide
				const float3 shadow_uv = clipspace_to_uv(shadow_pos);
				[branch]
				if (is_saturated(shadow_uv))
				{
					tap *= shadow_2D(sun, shadow_pos.z, shadow_uv.xy, cascade, DTid.xy);
					break;
				}
			}
			if (GetFrame().options & OPTION_BIT_VOLUMETRICCLOUDS_CAST_SHADOW)
			{
				tap *= shadow_2D_volumetricclouds(Q);
			}
			shadow += tap;
		}
		shadow /= (half)taps;

		float3 radiance = sun.GetColor().rgb;
		if (GetFrame().options & OPTION_BIT_REALISTIC_SKY)
		{
			radiance *= GetAtmosphericLightTransmittance(GetWeather().atmosphere, P, L, texture_transmittancelut);
		}
		light = froxel_intensity * froxel_albedo * sigma * radiance * shadow * ggFroxelPhase(dot(L, ray / rayLength));
	}

	if (froxel_flags & GG_FROXEL_FLAG_DEBUG)
	{
		light = sigma;
	}

	float4 result = float4(max(0, light), sigma);
	[branch]
	if (temporal && froxel_history != 0)
	{
		// the froxel's centre in the last frame's view: its screen place and view depth (w of a perspective projection) give
		// its place in the last frame's grid; outside it (newly in view) the new sample stands alone
		const float3 centre = eye + ggFroxelRay(ggFroxelColumnUV(DTid.xy)) * ggFroxelEdgeZ(DTid.z + 0.5);
		const float4 prev = mul(GetCamera().previous_view_projection, float4(centre, 1));
		if (prev.w > 0)
		{
			const float2 prevUV = clipspace_to_uv(prev.xy / prev.w);
			const float3 gridUVW = float3(prevUV / (float2(froxel_grid.xy) * GG_FROXEL_TILE * GetCamera().internal_resolution_rcp),
				ggFroxelEdgeOf(prev.w) / (float)froxel_grid.z);
			if (is_saturated(gridUVW) && prev.w >= froxel_z_near * 0.5)
			{
				const float4 history = input_history.SampleLevel(sampler_linear_clamp, gridUVW, 0);
				result = lerp(history, result, froxel_blend);
			}
		}
	}
	output[DTid] = result;
}
