#ifndef WI_SHADER_GG_SMOKESHADOW_HF
#define WI_SHADER_GG_SMOKESHADOW_HF

// GG (#315): what the smoke between a place and the sun leaves of its light: a map looking down the sun's rays round the camera, each
// sprite's own share of the light multiplied in (ggSmokeShadowPS), with how near the sun the smoke's top is, so what stands over it
// keeps its light. 1 with no smoke about. gg_smoke_x, y, z take a world place to the map's -1..1 and to 0..1 toward the sun
inline half gg_smoke_shadow(in float3 P)
{
	[branch]
	if (GetFrame().gg_smoke_index < 0)
		return 1;
	const float2 at = float2(dot(P, GetFrame().gg_smoke_x.xyz) + GetFrame().gg_smoke_x.w, dot(P, GetFrame().gg_smoke_y.xyz) + GetFrame().gg_smoke_y.w);
	const float edge = saturate((1 - max(abs(at.x), abs(at.y))) * 8);
	[branch]
	if (edge <= 0)
		return 1;
	const float4 smoke = bindless_textures[descriptor_index(GetFrame().gg_smoke_index)].SampleLevel(sampler_linear_clamp, at * float2(0.5, -0.5) + 0.5, 0);
	const float toward = dot(P, GetFrame().gg_smoke_z.xyz) + GetFrame().gg_smoke_z.w;
	return (half)lerp(1, smoke.r, saturate((smoke.a - toward) * GetFrame().gg_smoke_soft) * edge * GetFrame().gg_smoke_strength);
}

#endif // WI_SHADER_GG_SMOKESHADOW_HF
