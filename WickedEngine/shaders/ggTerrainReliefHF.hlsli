#ifndef GG_TERRAIN_RELIEF_HF
#define GG_TERRAIN_RELIEF_HF
// GG (#237): the ground with depth close by: stones stand out of the dirt and hide what is behind them. Each ground material can have a
// height picture (Height.dds beside its Color.dds: 1 its top, 0 GG_GROUND_RELIEF units below it, one scale for all), which the tile bake
// carries through the paint, the turns and the blends as it does the colour, in the surface atlas's alpha (a ground's reflectance is one
// constant, so nothing was lost there). The eye's ray is followed from the drawn ground down to where it meets that height, and all
// the ground's maps are read there. Faded out over the last metres of its reach and along a chunk's edge, past which its atlas ends

#define GG_GROUND_RELIEF 4.0		// world units, 10 cm
#define GG_GROUND_REFLECTANCE 0.004	// GameGuru's ground materials' own, as the atlas's 8 bits held it

// uv a chunk's own, dx and dy its steps to the next pixels; V to the eye, N the ground's normal, sun to the sun; dark how much of the
// sun the stones beside the point leave it
float2 gg_ground_relief(ShaderMaterial material, SamplerState sam, float2 uv, float2 uv_dx, float2 uv_dy, float3 V, float3 N, float3 sun, float dist, out float dark)
{
	dark = 1;
	const float size = GetScene().terrain.chunk_size;
	const float2 to_edge = min(uv, 1 - uv) * size;
	const float deep = GG_GROUND_RELIEF * GetFrame().gg_ground_depth * saturate((560 - dist) / 260) * saturate(min(to_edge.x, to_edge.y) * 0.1 - 0.1);
	const float facing = dot(V, N);
	[branch]
	if (deep < 0.03 || facing < 0.05 || size <= 0)
		return uv;
	const float2 per_unit = material.texMulAdd.xy / size;
	// the height by its finer step alone: one tap a read
	const float g = min(length(uv_dx), length(uv_dy));
	const float4 dx = float4(g, 0, g, 0), dy = float4(0, g, 0, g);
	const float2 slope = -(V - N * facing).xz / max(facing, 0.2) * deep * per_unit;
	const int steps = facing > 0.6 ? 5 : 9;
	float was = 1 - material.textures[SURFACEMAP].SampleGrad(sam, uv.xyxy, dx, dy).a;
	float at = 0;
	[branch]
	if (was <= 0.004)
	{
		// on a top, or a material with no height picture
		at = 0;
	}
	else
	{
		[loop]
		for (int i = 1; i <= steps; ++i)
		{
			const float t = i / (float)steps;
			const float h = 1 - material.textures[SURFACEMAP].SampleGrad(sam, (uv + slope * t).xyxy, dx, dy).a;
			if (h <= t)
			{
				const float over = max(0, was - at), under = t - h;
				at = lerp(at, t, over / max(over + under, 0.0001));
				break;
			}
			was = h;
			at = t;
		}
		uv += slope * at;
	}
	// what stands between it and the sun
	const float high = dot(sun, N);
	[branch]
	if (high > 0.05 && at > 0.04)
	{
		const float2 to_sun = (sun - N * high).xz / max(high, 0.12) * deep * per_unit;
		float shade = 0;
		[loop]
		for (int k = 1; k <= 3; ++k)
		{
			const float up = at * k / 3.5;
			shade = max(shade, at - up - (1 - material.textures[SURFACEMAP].SampleGrad(sam, (uv + to_sun * up).xyxy, dx, dy).a));
		}
		dark = 1 - 0.45 * saturate(shade * 6) * saturate(deep / 1.5);
	}
	return uv;
}

#endif // GG_TERRAIN_RELIEF_HF
