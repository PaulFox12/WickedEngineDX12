#include "ggFroxelFogHF.hlsli"
#include "fogHF.hlsli"

// GG (#263): the froxel grid laid over the scene at each pixel's own depth (the ocean traced as a plane, as it is not in the
// depth), blended as scene x a + rgb: the light gathered up to the pixel and the near haze's transmittance. Past the grid's
// range the fog's own scattering between the range and the pixel is added unshadowed (the tail), so the sky toward the sun
// keeps the glow the sun's volumetric light gave it

Texture3D<float4> input_integrated : register(t0);

// the grid at a place through a cubic B-spline across its columns (four linear taps), linear in depth: a lit volume's light
// can change a lot from one 14 px column to the next (leaf shadows in a dense column), and a linear tap shows the columns
inline float4 ggFroxelSmooth(float3 uvw)
{
	const float2 size = (float2)froxel_grid.xy;
	const float2 t = uvw.xy * size - 0.5;
	const float2 i = floor(t);
	const float2 f = t - i;
	const float2 f2 = f * f;
	const float2 f3 = f2 * f;
	const float2 w0 = (-f3 + 3 * f2 - 3 * f + 1) / 6;
	const float2 w1 = (3 * f3 - 6 * f2 + 4) / 6;
	const float2 w2 = (-3 * f3 + 3 * f2 + 3 * f + 1) / 6;
	const float2 w3 = f3 / 6;
	const float2 g0 = w0 + w1;
	const float2 g1 = w2 + w3;
	const float2 h0 = (i - 0.5 + w1 / max(g0, 1e-5)) / size;
	const float2 h1 = (i + 1.5 + w3 / max(g1, 1e-5)) / size;
	return g0.y * (g0.x * input_integrated.SampleLevel(sampler_linear_clamp, float3(h0.x, h0.y, uvw.z), 0) + g1.x * input_integrated.SampleLevel(sampler_linear_clamp, float3(h1.x, h0.y, uvw.z), 0))
		+ g1.y * (g0.x * input_integrated.SampleLevel(sampler_linear_clamp, float3(h0.x, h1.y, uvw.z), 0) + g1.x * input_integrated.SampleLevel(sampler_linear_clamp, float3(h1.x, h1.y, uvw.z), 0));
}

inline float4 ggFroxelGrid(float3 uvw)
{
	[branch]
	if (froxel_flags & GG_FROXEL_FLAG_SMOOTH)
		return ggFroxelSmooth(uvw);
	return input_integrated.SampleLevel(sampler_linear_clamp, uvw, 0);
}

float4 main(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
	const float2 screenUV = pos.xy * GetCamera().internal_resolution_rcp;
	const float3 ray = ggFroxelRay(screenUV);
	const float rayLength = length(ray);
	float z = texture_lineardepth[uint2(pos.xy)] * GetCamera().z_far;

	const ShaderOcean ocean = GetWeather().ocean;
	if ((froxel_flags & GG_FROXEL_FLAG_OCEAN) && ocean.IsValid() && ray.y < 0)
	{
		const float zOcean = (ocean.water_height - GetCamera().position.y) / ray.y;
		if (zOcean > 0 && zOcean < z)
			z = zOcean;
	}

	// the grid's texel: x and y by the columns (the grid overhangs the screen's right and bottom edges), z by the edge
	const float2 gridUV = pos.xy / (float2(froxel_grid.xy) * GG_FROXEL_TILE);
	const float e = ggFroxelEdgeOf(z);
	const float slices = (float)froxel_grid.z;
	float4 v;
	if (e < 1)
	{
		v = ggFroxelGrid(float3(gridUV, 0.5 / slices));
		const float share = saturate(z / max(ggFroxelEdgeZ(1), 0.001));
		v.rgb *= share;
		v.a = lerp(1, v.a, share);
	}
	else
	{
		v = ggFroxelGrid(float3(gridUV, (min(e, slices) - 0.5) / slices));
	}

	[branch]
	if ((froxel_flags & GG_FROXEL_FLAG_TAIL) && (froxel_flags & GG_FROXEL_FLAG_SUN) && z > froxel_z_range && froxel_tail > 0)
	{
		ShaderEntity sun = load_entity(directional_lights().first_item() + froxel_sun);
		const float3 L = sun.GetDirection();
		const float3 V = ray / rayLength;
		const float3 eye = GetCamera().position;
		const float fogFar = GetFogAmount(z * rayLength, eye, V);
		const float fogNear = GetFogAmount(froxel_z_range * rayLength, eye, V);
		float3 radiance = sun.GetColor().rgb;
		if (GetFrame().options & OPTION_BIT_REALISTIC_SKY)
		{
			radiance *= GetAtmosphericLightTransmittance(GetWeather().atmosphere, eye + ray * froxel_z_range, L, texture_transmittancelut);
		}
		v.rgb += froxel_tail * froxel_intensity * froxel_albedo * ggFroxelPhase(dot(L, V)) * radiance * max(0, fogFar - fogNear) * v.a;
	}

	return float4(max(0, v.rgb), saturate(v.a));
}
