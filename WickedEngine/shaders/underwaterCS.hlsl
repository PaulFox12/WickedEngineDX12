#include "globals.hlsli"
#include "ShaderInterop_Postprocess.h"
#include "oceanSurfaceHF.hlsli"
#include "lightingHF.hlsli"

PUSHCONSTANT(postprocess, PostProcess);

Texture2D<float4> input : register(t0);

RWTexture2D<float4> output : register(u0);

// GG (#316): the light the waves let in at a place on the surface: moving patches a few metres across, about 1 on average
float gg_beams(in float2 xz, in float t)
{
	const float2 a = xz * 0.035;
	const float2 b = xz.yx * 0.083 + 3.7;
	const float s0 = sin(a.x + 1.6 * sin(a.y * 0.8 + t * 0.5)) * sin(a.y * 1.2 + 1.4 * sin(a.x * 0.7 - t * 0.4));
	const float s1 = sin(b.x + 1.5 * sin(b.y * 0.9 - t * 0.7)) * sin(b.y * 1.1 + 1.3 * sin(b.x * 0.8 + t * 0.6));
	const float v = saturate(0.5 + 0.38 * s0 + 0.22 * s1);
	return v * v * v * 5.0;
}

[numthreads(POSTPROCESS_BLOCKSIZE, POSTPROCESS_BLOCKSIZE, 1)]
void main(uint3 DTid : SV_DispatchThreadID)
{
	float2 uv = (DTid.xy + 0.5f) * postprocess.resolution_rcp;

	// Unproject near plane and determine for every pixel if it's below water surface:
	float4 clipspace = float4(uv_to_clipspace(uv), 0.2, 1); // push further away from near plane
	float4 unproj = mul(GetCamera().inverse_view_projection, clipspace);
	unproj.xyz /= unproj.w;
	float3 world_pos = unproj.xyz;
	const ShaderOcean ocean = GetWeather().ocean;
	float3 ocean_pos = float3(world_pos.x, ocean.water_height, world_pos.z);
	[branch]
	if (ocean.texture_displacementmap >= 0)
	{
		const float2 ocean_uv = ocean_pos.xz * ocean.patch_size_rcp;
		Texture2D texture_displacementmap = bindless_textures[descriptor_index(ocean.texture_displacementmap)];
		const float3 displacement = texture_displacementmap.SampleLevel(sampler_linear_wrap, ocean_uv, 0).xzy * OCEAN_M_TO_UNITS;
		ocean_pos += displacement;
	}

	const float4 original_color = input.SampleLevel(sampler_linear_mirror, uv, 0);
	float4 color = original_color;

	// GG delta 1.23: the SUBMERGED view fogs using its OWN colour + density (underwater_color /
	// underwater_fog_density), decoupled from the water SURFACE colour/alpha so a transparent
	// surface can coexist with a properly-fogged underwater view. density <= 0 falls back to the
	// stock behaviour (surface water_color / water_color.a).
	const float  uw_density = ocean.underwater_fog_density > 0 ? ocean.underwater_fog_density : ocean.water_color.a;
	float3 uw_color   = ocean.underwater_fog_density > 0 ? ocean.underwater_color.rgb   : ocean.water_color.rgb;

	// GG (#316): the water's own light: the sun and sky on it against the light at which its colour shows as chosen (as the
	// surface's tint, wi::gg_ocean_tintlight), and less of it deeper down
	const float gg_shafts = postprocess.params0.y;
	const float gg_wobble = postprocess.params0.z;
	const float gg_line = postprocess.params0.w;
	const float3 gg_L = GetSunDirection();
	float3 gg_sun = GetSunColor();
	if (GetFrame().options & OPTION_BIT_REALISTIC_SKY)
	{
		gg_sun *= GetAtmosphericLightTransmittance(GetWeather().atmosphere, GetCamera().position, gg_L, texture_transmittancelut);
	}
	const float gg_camera_depth = max(0, ocean.water_height - GetCamera().position.y);
	const float gg_day = saturate(dot(GetAmbient(float3(0, 1, 0)) + gg_sun * saturate(gg_L.y), float3(0.2126, 0.7152, 0.0722)) / postprocess.params1.y);
	const float gg_water_light = lerp(1, gg_day * lerp(1, 0.45, saturate(gg_camera_depth / 1500)), postprocess.params1.x);
	uw_color *= gg_water_light;

	if (world_pos.y < ocean_pos.y) // if below water surface, apply effects
	{
#if 0
		// It's not realistic to apply much refraction underwater to camera, but looks cool:
		uv += sin(uv * 10 + GetFrame().time * 5) * 0.005;
		uv += sin(-uv.y * 5 + GetFrame().time * 2) * 0.005;
		color = input.SampleLevel(sampler_linear_mirror, uv, 0);
#endif

		[branch]
		if (gg_wobble > 0) // GG (#316): the view sways a little, not at the picture's edges
		{
			const float t = GetTime();
			const float2 p = float2(uv.x * postprocess.resolution.x * postprocess.resolution_rcp.y, uv.y);
			const float2 sway = float2(sin(p.y * 17 + t * 1.3) + 0.6 * sin(p.y * 31 - t * 1.9 + p.x * 9), sin(p.x * 15 - t * 1.1) + 0.6 * sin(p.x * 27 + t * 1.7 + p.y * 11));
			const float2 edge = saturate(min(uv, 1 - uv) * 20);
			uv += sway * (0.0011 * gg_wobble * min(edge.x, edge.y));
			color = input.SampleLevel(sampler_linear_mirror, uv, 0);
		}

		const float depth = texture_depth.SampleLevel(sampler_point_clamp, uv, 0);
		float3 surface_position = reconstruct_position(uv, depth);

		const float3 V = normalize(GetCamera().position.xyz - unproj.xyz);

		// The ocean is not rendered into the lineardepth unfortunately, so we also trace it:
		//	Otherwise the ocean surface could be same as infinite depth and incorrectly fogged
		float3 ocean_surface_pos = intersectPlaneClampInfinite(GetCamera().position, V, float3(0, 1, 0), ocean.water_height);
		float2 ocean_surface_uv = ocean_surface_pos.xz * ocean.patch_size_rcp;
		Texture2D texture_displacementmap = bindless_textures[descriptor_index(ocean.texture_displacementmap)];
		const float3 displacement = texture_displacementmap.SampleLevel(sampler_linear_wrap, ocean_surface_uv, 0).xzy * OCEAN_M_TO_UNITS;
		ocean_surface_pos += displacement;
		const float ocean_dist = length(ocean_surface_pos - GetCamera().position);

		[branch]
		if (ocean.texture_displacementmap >= 0)
		{
			const float2 ocean_uv = surface_position.xz * ocean.patch_size_rcp;
			Texture2D texture_displacementmap = bindless_textures[descriptor_index(ocean.texture_displacementmap)];
			const float3 displacement = texture_displacementmap.SampleLevel(sampler_linear_wrap, ocean_uv, 0).xzy * OCEAN_M_TO_UNITS;
			surface_position += displacement;
		}
		const float distance_from_surface = distance(GetCamera().position, surface_position) * 0.1;
		float water_depth = ocean_pos.y - surface_position.y;
		water_depth = max(min(distance_from_surface, ocean_dist), water_depth);
		// GGMAX 3.120: a GG stand-in OPAQUE ceiling (Water Bake) is not in texture_depth, so a ceiling pixel's
		// depth is whatever lies ABOVE the water, and the stock min(0.1 x dist, ocean_dist) lets shore terrain
		// ghost through. An opaque ceiling: the light crossed exactly ocean_dist of water. (V points to the
		// camera, so V.y < 0 = an upward ray; sky reconstructs at the far plane and gets the same as stock.)
		[branch]
		if (postprocess.params0.x > 0 && V.y < 0 && ocean_dist < distance(GetCamera().position, surface_position))
			water_depth = ocean_dist;

		[branch]
		if (ocean.gg_fog_max > ocean.gg_fog_min && ocean.gg_fog_max > 0)
		{
			// GG: a script's SetWaterFog, as GameGuru's DX11 object shader fogs under water (ApplyFog): the light's path
			// through the water (to a point under it and up to the surface; through the surface, the camera's way to it),
			// no fog nearer than the minimum, nearly full by the maximum, never less than the minimum amount, toward the
			// water colour, darker looking down
			const float path = surface_position.y < ocean.water_height ?
				distance(GetCamera().position, surface_position) + (ocean.water_height - surface_position.y) : ocean_dist;
			const float clear = min(saturate(1 - ocean.extinction_color.w), exp(max(0, path - ocean.gg_fog_min) * 4.0 / (ocean.gg_fog_min - ocean.gg_fog_max)));
			const float fade = V.y * 0.5 + 0.5;
			color.rgb = lerp(ocean.water_color.rgb * gg_water_light * (1.0 - fade * fade), color.rgb, clear);
		}
		else
		{
			float waterfog = saturate(exp(-water_depth * uw_density));
			float3 transmittance = saturate(exp(-water_depth * ocean.extinction_color.rgb * uw_density));
			color.rgb *= transmittance;
			color.rgb = lerp(uw_color, color.rgb, waterfog);
		}
		
		// GG (#316): the sun's shafts: the light let in by the waves followed down along the sun's refracted way, gathered along
		// the view ray (closer together near the eye), thinned by the water it has passed; brightest toward the sun
		[branch]
		if (gg_shafts > 0 && gg_L.y > 0.02)
		{
			const float3 S = -refract(-gg_L, float3(0, 1, 0), 1.0 / 1.333);
			const float3 dir = -V;
			const float k = ocean.gg_fog_max > ocean.gg_fog_min && ocean.gg_fog_max > 0 ? 4.0 / (ocean.gg_fog_max - ocean.gg_fog_min) : clamp(uw_density, 0.0005, 0.02);
			float reach = min(3.0 / k, distance(GetCamera().position, surface_position));
			if (dir.y > 0.0001)
				reach = min(reach, gg_camera_depth / dir.y);
			const float t = GetTime();
			float sum = 0, plain = 0;
			[loop]
			for (uint i = 0; i < 24; ++i)
			{
				const float f = (i + 0.5) / 24.0;
				const float at = reach * f * f;
				const float slant = max(0, gg_camera_depth - dir.y * at) / S.y;
				const float2 entry = GetCamera().position.xz + dir.xz * at + S.xz * slant;
				const float sharp = exp(-(at + slant * 0.5) * 0.0011);
				const float share = exp(-k * (at + slant * 0.5)) * (reach * 2 * f / 24.0) * k;
				sum += lerp(1, gg_beams(entry, t), sharp) * share;
				plain += share;
			}
			// the beams against the light between them: a ray crosses many, which evens them out to a veil over the whole view
			sum = max(0, plain * 0.22 + (sum - plain) * 2.6);
			const float g = 0.55;
			const float mu = dot(dir, S);
			const float phase = (1 - g * g) / (4 * PI * pow(max(0.001, 1 + g * g - 2 * g * mu), 1.5));
			const float3 tint = lerp(ocean.water_color.rgb / max(0.001, max(ocean.water_color.r, max(ocean.water_color.g, ocean.water_color.b))), 1, 0.1);
			color.rgb += gg_shafts * 0.35 * gg_sun * saturate(gg_L.y * 4) * tint * sum * phase;
		}

		//color = float4(1, 0, 0, 1);
	}

	// Transition at intersection:
	float intersection_direction = world_pos.y - ocean_pos.y;
	float intersection_distance = abs(intersection_direction);
	float intersection_blend = gg_line > 0 ? 0.85 * exp(-intersection_distance * 9 / gg_line) : saturate(exp(-intersection_distance * 100)); // GG (#316): in inches the stock's was a hair
	float3 intersection_color = gg_line > 0 ? uw_color * 0.6 : uw_color;
	color.rgb = lerp(color.rgb, intersection_color, intersection_blend);
	
	output[DTid.xy] = color;
}
