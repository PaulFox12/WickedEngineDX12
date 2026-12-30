#ifndef GG_TRACKS_HF
#define GG_TRACKS_HF

// GG (#320): the tracks and footprints pressed into the ground at P (ggTracksCS): how far, 0 to 1, below 0 the soil pushed up beside, and
// the ground's normal turned by their sides. 0 with none about or past the map
inline float gg_ground_tracks(in float3 P, in float dist, inout float3 N)
{
	[branch]
	if (GetFrame().gg_tracks_index < 0)
		return 0;
	const float2 away = abs(P.xz - GetFrame().gg_tracks_centre);
	const float edge = saturate((GG_TRACKS_MAP * 0.5 - 80 - max(away.x, away.y)) / 200);
	[branch]
	if (edge <= 0)
		return 0;
	Texture2D<float> map = bindless_textures_float[descriptor_index(GetFrame().gg_tracks_index)];
	const float wide = clamp(dist / 700, 0.75, 4);
	const float2 uv = P.xz / GG_TRACKS_MAP;
	const float g = wide / GG_TRACKS_MAP;
	const float x0 = map.SampleLevel(sampler_linear_wrap, uv - float2(g, 0), 0), x1 = map.SampleLevel(sampler_linear_wrap, uv + float2(g, 0), 0);
	const float z0 = map.SampleLevel(sampler_linear_wrap, uv - float2(0, g), 0), z1 = map.SampleLevel(sampler_linear_wrap, uv + float2(0, g), 0);
	const float mid = map.SampleLevel(sampler_linear_wrap, uv, 0);
	const float h = ((x0 + x1 + z0 + z1 + mid * 2) / 6 * 255 - 128) / 127;
	[branch]
	if (abs(h) < 0.004)
		return 0;
	const float2 slope = float2(x1 - x0, z1 - z0) * (255.0 / 127.0) / (2 * wide) * GetFrame().gg_tracks_relief;
	N = normalize(N - float3(slope.x, 0, slope.y) * saturate((2000 - dist) / 1200) * edge);
	return -h * edge;
}

// GG (#343): the rubber sliding tyres left on hard ground at P, 0 to 1
inline float gg_ground_rubber(in float3 P)
{
	[branch]
	if (GetFrame().gg_rubber_index < 0)
		return 0;
	const float2 away = abs(P.xz - GetFrame().gg_tracks_centre);
	const float edge = saturate((GG_TRACKS_MAP * 0.5 - 80 - max(away.x, away.y)) / 200);
	[branch]
	if (edge <= 0)
		return 0;
	Texture2D<float> map = bindless_textures_float[descriptor_index(GetFrame().gg_rubber_index)];
	// no mips: a pixel that takes in more than a texel reads four about it
	const float2 uv = P.xz / GG_TRACKS_MAP;
	const float2 g = clamp(max(abs(ddx_coarse(P.xz)), abs(ddy_coarse(P.xz))) * 0.25, 0.25, 8) / GG_TRACKS_MAP;
	return edge * 0.25 * (map.SampleLevel(sampler_linear_wrap, uv + float2(g.x, g.y), 0) + map.SampleLevel(sampler_linear_wrap, uv + float2(-g.x, g.y), 0)
		+ map.SampleLevel(sampler_linear_wrap, uv + float2(g.x, -g.y), 0) + map.SampleLevel(sampler_linear_wrap, uv - g, 0));
}

#endif // GG_TRACKS_HF
