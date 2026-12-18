#ifndef GG_FROXEL_SAMPLE_HF
#define GG_FROXEL_SAMPLE_HF
#include "globals.hlsli"

// GG (#263 stage 2b): the froxel fog between the eye and a point, for what is drawn after the grid's apply pass (emitted
// particles, transparent objects): rgb the light gathered on the way, a the transmittance, as the apply pass reads them
// (ggFroxelApplyPS.hlsl, its unshadowed tail past the grid's range left out); none, (0, 0, 0, 1), with the froxels off or
// from another camera than the one the grid was laid from. Over a pixel drawn blended as src x a + dst x (1 - a) the colour
// is then colour x transmittance + light (an additive one only dims, a premultiplied one takes the light x its opacity)
inline half4 GGFroxelAt(float3 P)
{
	[branch]
	if (GetFrame().gg_froxel_index < 0 || distance(GetCamera().position, GetFrame().gg_froxel_eye) > 1)
		return half4(0, 0, 0, 1);
	const float4 clip = mul(GetCamera().view_projection, float4(P, 1));
	if (clip.w <= 0)
		return half4(0, 0, 0, 1);
	const float2 uv = clip.xy / clip.w * float2(0.5, -0.5) + 0.5;
	const float z = dot(P - GetCamera().position, GetCamera().forward);
	const float slices = GetFrame().gg_froxel_slices;
	const float n = GetFrame().gg_froxel_near;
	const float e = slices * log(max(z, n) / n) * GetFrame().gg_froxel_log_ratio_rcp;
	const float2 gridUV = uv * GetFrame().gg_froxel_uvscale;
	Texture3D<float4> grid = bindless_textures3D[descriptor_index(GetFrame().gg_froxel_index)];
	float4 v;
	if (e < 1)
	{
		v = grid.SampleLevel(sampler_linear_clamp, float3(gridUV, 0.5 / slices), 0);
		const float edge1 = n * exp(1 / slices / GetFrame().gg_froxel_log_ratio_rcp);
		const float share = saturate(z / max(edge1, 0.001));
		v.rgb *= share;
		v.a = lerp(1, v.a, share);
	}
	else
	{
		v = grid.SampleLevel(sampler_linear_clamp, float3(gridUV, (min(e, slices) - 0.5) / slices), 0);
	}
	return half4(max(0, v.rgb), saturate(v.a));
}

#endif // GG_FROXEL_SAMPLE_HF
