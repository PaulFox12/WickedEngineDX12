#define DISABLE_DECALS
#define DISABLE_ENVMAPS
#define DISABLE_TRANSPARENT_SHADOWMAP
#define DISABLE_SOFT_SHADOWMAP
#define TRANSPARENT
#define WATER
#include "globals.hlsli"
#include "oceanSurfaceHF.hlsli"
#include "objectHF.hlsli"

Texture2D<float4> texture_ocean_displacementmap : register(t0);
Texture2D<float4> texture_gradientmap : register(t1);

// GG (2026-11-18): the velocity buffer is a second target in the main pass (wi::gg_ocean_fsr), written as the visibility pass
// writes a still surface's: this pixel taken back by the camera's rotation and move at its own depth; the waves' own motion
// is left to FSR as a change of shading. Elsewhere the second output has no target and goes nowhere. Its alpha is the
// colour's, so the velocity fades out with the sea in the distance as the colour does
struct GGOceanOut
{
	float4 color : SV_Target0;
	float4 velocity : SV_Target1;
};

[earlydepthstencil]
GGOceanOut main(PSIn input)
{
	float lineardepth = GetCamera().IsOrtho() ? ((1 - input.pos.z) * GetCamera().z_far) : input.pos.w;
	half4 color = xOceanWaterColor;
	// GG BR-0039 round 2 (Lee 11-14, "Same as Water Bake"): with the DX11 water fog on (xOceanFogMax > 0, camera above
	// the water) the Water Base Color alpha is a MINIMUM OPACITY, as GG's Water Bake treats it (GGWaterBakePS: fade capped
	// at 1 - max(Water Fog Minimum, A)) - not stock Wicked's exp(-depth x A) extinction, which made any A > 0 water (the
	// Plains biome sets 255) opaque within inches and the Water Fog sliders inert. DX11 ignored A. A 0 = DX11 exactly.
	const float gg_wc_alpha = color.a;
	const bool gg_fog_on = xOceanFogMax > 0 && (GetCamera().position.y - xOceanWaterHeight) >= 0;
	const float gg_extinction_a = gg_fog_on ? 0 : gg_wc_alpha;
	float2 ScreenCoord = input.pos.xy * GetCamera().internal_resolution_rcp;
	
	float3 V = input.GetViewVector();
	float dist = length(V);
	V /= dist;
	
	uint2 pixel = input.pos.xy;

	const half gradient_fade = saturate(dist * 0.001 / OCEAN_M_TO_UNITS); // GG: over 1,000 m as DX11's, the distance in inches
	const half4 gradientNear = texture_gradientmap.Sample(sampler_aniso_wrap, input.uv);
	const half4 gradientFar = texture_gradientmap.Sample(sampler_aniso_wrap, input.uv * 0.125);
	half4 gradient = lerp(gradientNear, gradientFar, gradient_fade);
	// GG (#316): finer ripples close by, the same waves at a half, a quarter and an eighth of their size: without them the water
	// a few metres off is as smooth as oil
	const half gg_fine_share = xOceanFine * saturate(2 - dist / (100 * OCEAN_M_TO_UNITS));
	[branch]
	if (gg_fine_share > 0)
	{
		half2 gg_fine = 0;
		[unroll]
		for (uint gg_i = 1; gg_i <= 3; ++gg_i)
			gg_fine += texture_gradientmap.Sample(sampler_aniso_wrap, input.uv * float(1u << gg_i)).rg;
		gradient.rg += gg_fine * (gg_fine_share / 3);
	}
	
	[branch]
	if (GetCamera().texture_waterriples_index >= 0)
	{
		gradient.rg += bindless_textures_half4[descriptor_index(GetCamera().texture_waterriples_index)].SampleLevel(sampler_linear_clamp, ScreenCoord, 0).rg * 0.025;
	}

	Surface surface;
	surface.init();
	surface.SetReceiveShadow(true);
	surface.pixel = pixel;
	float depth = input.pos.z;
	surface.albedo = color.rgb;
	surface.f0 = 0.02;
	surface.roughness = 0.1;
	surface.P = input.GetPos3D();
	surface.N = normalize(float3(gradient.x, xOceanTexelLength * 2, gradient.y));
	// GG (#296): the local wave layer's slope on the normal, the sea's own slope eased where it is calmed, its foam
	float gg_local_foam = 0;
	[branch]
	if (xOceanLocalIdx.x >= 0)
	{
		const float2 gg_luv = (surface.P.xz - xOceanLocal.xy) * xOceanLocal.z;
		if (all(gg_luv > 0) && all(gg_luv < 1))
		{
			Texture2D gg_lt = bindless_textures[descriptor_index(xOceanLocalIdx.x)];
			const float gg_du = xOceanLocal.w;
			const float4 gg_ls = gg_lt.SampleLevel(sampler_linear_clamp, gg_luv, 0);
			const float gg_edge = saturate(min(min(gg_luv.x, gg_luv.y), min(1 - gg_luv.x, 1 - gg_luv.y)) * xOceanLocalShape.w);
			const float gg_hx = gg_lt.SampleLevel(sampler_linear_clamp, gg_luv + float2(gg_du, 0), 0).x - gg_lt.SampleLevel(sampler_linear_clamp, gg_luv - float2(gg_du, 0), 0).x;
			const float gg_hz = gg_lt.SampleLevel(sampler_linear_clamp, gg_luv + float2(0, gg_du), 0).x - gg_lt.SampleLevel(sampler_linear_clamp, gg_luv - float2(0, gg_du), 0).x;
			float3 gg_n = surface.N / max(surface.N.y, 0.001);
			gg_n.xz *= 1 - xOceanLocalShape.y * gg_ls.z * gg_edge;
			gg_n.xz -= float2(gg_hx, gg_hz) / (2 * xOceanLocalShape.x) * gg_edge;
			surface.N = normalize(gg_n);
			gg_local_foam = saturate(gg_ls.w * gg_edge * xOceanLocalShape.z);
		}
	}
	surface.V = V;
	surface.sss = 1;
	surface.sss_inv = 1.0f / ((1 + surface.sss) * (1 + surface.sss));
	surface.extinction = xOceanExtinctionColor.rgb;
	surface.update();

	Lighting lighting;
	lighting.create(0, 0, GetAmbient(surface.N), 0);

	// GG: water under cover (a bridge deck, a pier, a rock arch) loses the sky's light as the ground round it does (#284's sky map: a
	// cell of it standing over the water by more than the margin, full at twice it; wi::gg_ocean_cover), blended smoothly between the
	// cells: one cell's answer each drew their straight edges on the water
	[branch]
	if (xOceanSkyMapIndex >= 0)
	{
		const float2 at = (surface.P.xz - xOceanSkyMap.xy) / xOceanSkyHeight.z;
		const float2 cell = floor(at);
		const float2 f = at - cell - 0.5;
		const float3 wx = float3(0.5 * (0.5 - f.x) * (0.5 - f.x), 0.75 - f.x * f.x, 0.5 * (0.5 + f.x) * (0.5 + f.x));
		const float3 wz = float3(0.5 * (0.5 - f.y) * (0.5 - f.y), 0.75 - f.y * f.y, 0.5 * (0.5 + f.y) * (0.5 + f.y));
		const float cells = xOceanSkyHeight.z * xOceanSkyMap.z;	// one over the cells across
		float covered = 0;
		[unroll]
		for (uint k = 0; k < 9; k++)
		{
			const float2 uv = (cell + float2(k % 3, k / 3) - 0.5) * cells;
			const float low = bindless_textures_float[descriptor_index(xOceanSkyMapIndex)].SampleLevel(sampler_point_clamp, uv, 0) * xOceanSkyHeight.y + xOceanSkyHeight.x;
			covered += wx[k % 3] * wz[k / 3] * saturate((low - surface.P.y - xOceanSkyHeight.w) / xOceanSkyHeight.w);
		}
		lighting.indirect.diffuse *= lerp((half)1, (half)xOceanSkyCoverKeep, (half)covered);
	}

	TiledLighting(surface, lighting, GetFlatTileIndex(pixel));

	// GG: the Water Base Color's see-through tint lit by the light on the water: its diffuse light (the sun with its shadows, the
	// sky, lamps) over wi::gg_ocean_tintlight, at most 1, so a clear day's water looks as chosen and night, shade and the water
	// under a deck darken with the ground round them (the user's run 2688); 0 unlit, as before
	const half3 gg_light_sky = lighting.indirect.diffuse;
	const half3 gg_light_direct = lighting.direct.diffuse;
	const half3 gg_lum = half3(0.2126, 0.7152, 0.0722);
	half gg_tint_light = 1;
	[branch]
	if (xOceanTintLight > 0)
	{
		gg_tint_light = (half)saturate(dot(gg_light_sky + gg_light_direct, gg_lum) / xOceanTintLight);
	}
	const half3 gg_tint = color.rgb * gg_tint_light;

	const float bump_strength = 0.1;
	
	float4 water_plane = GetCamera().reflection_plane;
	
	[branch]
	if (GetCamera().texture_reflection_index >= 0)
	{
		//REFLECTION
		float4 reflectionPos = mul(GetCamera().reflection_view_projection, float4(surface.P, 1));
		float2 reflectionUV = clipspace_to_uv(reflectionPos.xy / reflectionPos.w) + surface.N.xz * bump_strength;
		half4 reflectiveColor = bindless_textures[descriptor_index(GetCamera().texture_reflection_index)].SampleLevel(sampler_linear_mirror, reflectionUV, 0);
		[branch]
		if(GetCamera().texture_reflection_depth_index >=0)
		{
			// GGMAX 3.90: sampler_point_clamp -> sampler_linear_clamp. This depth drives a hard
			// exp() blend, so a point tap snaps between adjacent quarter-res texels. Inert on a
			// level whose Water Base Color alpha is 0 (GG's default - the lerp becomes exp(0)=1),
			// which is why this is a rider and not the fix. Twin: objectHF.hlsli.
			float reflectiveDepth = bindless_textures[descriptor_index(GetCamera().texture_reflection_depth_index)].SampleLevel(sampler_linear_clamp, reflectionUV, 0).r;
			float3 reflectivePosition = reconstruct_position(reflectionUV, reflectiveDepth, GetCamera().reflection_inverse_view_projection);
			float water_depth = -dot(float4(reflectivePosition, 1), water_plane);
			water_depth += texture_ocean_displacementmap.SampleLevel(sampler_linear_wrap, reflectivePosition.xz * xOceanPatchSizeRecip, 0).z * OCEAN_M_TO_UNITS; // texture contains xzy!
			reflectiveColor.rgb = lerp(gg_tint, reflectiveColor.rgb, saturate(exp(-water_depth * gg_extinction_a)));
		}
		lighting.indirect.specular = reflectiveColor.rgb * surface.F * saturate(dist * 0.1 / OCEAN_M_TO_UNITS); // fade out very close to camera, doesn't look good (GG: 10 m, the distance in inches)
	}
	else
	{
		lighting.indirect.specular = EnvironmentReflection_Global(surface);
	}

	float water_depth = FLT_MAX;
	bool gg_dx11_water = false; // GG BR-0039: the DX11 water fog ran - composite as DX11 below

	[branch]
	if (GetCamera().texture_refraction_index >= 0)
	{
		// Water refraction:
		const float camera_above_water = dot(float4(GetCamera().position, 1), water_plane) < 0; 
		Texture2D texture_refraction = bindless_textures[descriptor_index(GetCamera().texture_refraction_index)];
		// First sample using full perturbation:
		float2 refraction_uv = ScreenCoord.xy + surface.N.xz * bump_strength;
		float refraction_depth = find_max_depth(refraction_uv, 2, 2);
		float3 refraction_position = reconstruct_position(refraction_uv, refraction_depth);
		water_depth = -dot(float4(refraction_position, 1), water_plane);
		water_depth += texture_ocean_displacementmap.SampleLevel(sampler_linear_wrap, refraction_position.xz * xOceanPatchSizeRecip, 0).z * OCEAN_M_TO_UNITS; // texture contains xzy!
		if (camera_above_water && V.y < 0)
			water_depth = -water_depth;
		if (water_depth <= 0)
		{
			// Above water, fill holes by taking unperturbed sample:
			refraction_uv = ScreenCoord.xy;
		}
		else
		{
			// Below water, compute perturbation according to first sample water depth:
			refraction_uv = ScreenCoord.xy + surface.N.xz * bump_strength * saturate(1 - exp(-water_depth / OCEAN_M_TO_UNITS)); // GG: the depth in metres
		}
		surface.refraction.rgb = texture_refraction.SampleLevel(sampler_linear_mirror, refraction_uv, 0).rgb;
		// Recompute depth params again with actual perturbation:
		refraction_depth = texture_depth.SampleLevel(sampler_point_clamp, refraction_uv, 0);
		refraction_position = reconstruct_position(refraction_uv, refraction_depth);
		water_depth = max(water_depth, -dot(float4(refraction_position, 1), water_plane));
		water_depth += texture_ocean_displacementmap.SampleLevel(sampler_linear_wrap, refraction_position.xz * xOceanPatchSizeRecip, 0).z * OCEAN_M_TO_UNITS; // texture contains xzy!
		if (camera_above_water && V.y < 0)
			water_depth = -water_depth;
		// Water fog computation:
		float waterfog = saturate(exp(-water_depth * gg_extinction_a));
		float3 transmittance = saturate(exp(-water_depth * surface.extinction * gg_extinction_a));
		surface.refraction.a = waterfog;
		surface.refraction.rgb *= transmittance;
		// GG (#325): what the water takes out of the light, the red first, by the metres it came through: down to the bed and back up
		// to the eye (the water fog below fades all colours alike, and switches the extinction above off)
		[branch]
		if (xOceanAbsorb.w > 0 && GetCamera().position.y >= xOceanWaterHeight)
		{
			const float gg_bed = texture_lineardepth.SampleLevel(sampler_point_clamp, refraction_uv, 0) * GetCamera().z_far;
			const float gg_back = max(0, gg_bed - lineardepth) * dist / max(lineardepth, 0.001);
			const float gg_down = gg_back * saturate(abs(V.y));
			const float gg_way = min(400, (gg_back + gg_down) / OCEAN_M_TO_UNITS);
			const float3 gg_left = exp(-xOceanAbsorb.rgb * (xOceanAbsorb.w * gg_way));
			// and the light the water sends back up (gg_ocean_scatter, the share a metre): by how deep the bed lies under it, not by how far
			// the eye looks through it (from low down an inch of water over a far bank came out as bright as a lagoon), its red lost first:
			// clear at the edge, turquoise by a metre or two, and gone into the water's own colour below about 20. A pale bed throws the
			// light back up through it, dark mud and rock hardly any (the bed's brightness for the light on the water, from a smaller copy)
			[branch]
			if (any(xOceanScatter.rgb > 0))
			{
				const float gg_deep = gg_down / OCEAN_M_TO_UNITS;
				const float3 gg_lost = max(2 * xOceanAbsorb.rgb * xOceanAbsorb.w, 0.001);
				const float3 gg_light = gg_light_direct / PI + gg_light_sky;
				const float gg_pale = dot(texture_refraction.SampleLevel(sampler_linear_mirror, refraction_uv, 3).rgb, gg_lum) / max(dot(gg_light, gg_lum), 0.0001);
				const float3 gg_sent = xOceanScatter.rgb * (1 - exp(-gg_lost * min(gg_deep, 200))) / gg_lost * exp(-gg_deep / 12) * smoothstep(0.03, 0.3, gg_pale);
				surface.refraction.rgb = surface.refraction.rgb * (half3)gg_left + (half3)(gg_sent * gg_light);
			}
			else
				surface.refraction.rgb *= (half3)gg_left;
		}
		// GG delta 1.24: tint the see-through (refraction) toward the Water Base Color with depth,
		// so a chosen colour is visible even on fully-transparent water (color.a == 0) — clear
		// shallows, coloured depths. xOceanWaterColorDepth 0 = off (stock).
		surface.refraction.rgb = lerp(surface.refraction.rgb, gg_tint, saturate(abs(water_depth) * xOceanWaterColorDepth));
		// GG BR-0039: DX11's water fog (DX11 oceanSurfacePS "apply water fog"). The see-through fades
		// toward the LIT water colour - ApplyLighting's lerp(albedo * diffuse, refraction, refraction.a)
		// - by the thickness of water along the view ray: the linear-depth gap from the surface to the
		// bed (sky = z_far: open water goes opaque), boosted by the camera height as DX11 did. Same
		// maths as GG's Water Bake (GGWaterBakePS). Camera below the water: unchanged (underwaterCS
		// fogs that view). xOceanFogMax 0 = off (stock).
		// ⚠ Not the stock "camera_above_water" above: reflection_plane is (0,1,0,-height), so that one is
		// TRUE with the camera BELOW the water (its sign is only used to flip water_depth). DX11 tested
		// the camera Y against the water height directly, and so does this.
		const float camera_height = GetCamera().position.y - xOceanWaterHeight;
		[branch]
		if (gg_fog_on)
		{
			const float bedZ = texture_lineardepth.SampleLevel(sampler_point_clamp, refraction_uv, 0) * GetCamera().z_far;
			float t = max(0, bedZ - lineardepth);
			t += t * camera_height / max(dist, 0.0001);
			float fade = exp(-4.0 * max(0, t - xOceanFogMin) / max(xOceanFogMax - xOceanFogMin, 0.1));
			fade = min(saturate(1 - max(xOceanFogMinAmount, gg_wc_alpha)), fade);   // + the authored A as a floor (Water Bake)
			surface.refraction.a *= fade;
			gg_dx11_water = true;
		}
		color.a = 1;
	}
	
#if 1
	// FOAM:
	// All the constants below were tuned for a world measured in METERS. xOceanFoamUnitScale
	// converts world distances/positions into those tuned units (1 = stock; GGMAX passes
	// ~0.0254 because its world is inch-scaled — without this the shore band is ~40x too thin
	// and the foam noise repeats every inch). xOceanFoamAmount is an artistic intensity knob.
	const float foam_unit = xOceanFoamUnitScale;
	float water_depth_diff = abs(texture_lineardepth[pixel] * GetCamera().z_far - lineardepth) * foam_unit; // Note: for the shore foam, this is more accurate than water plane distance
	float water_depth_foam = water_depth * foam_unit;
	float2 foamP = surface.P.xz * foam_unit;
	float foam_shore = saturate(exp(-water_depth_diff * 2));
	float foam_wave = pow(saturate(gradient.a), 4) * saturate(exp(-water_depth_foam * 0.1));
	float foam_combined = saturate(foam_shore + foam_wave + gg_local_foam);
	float foam_simplex = 0;
	float foam_voronoi = 0;
	[branch]
	if (xOceanFoamAmount > 0 && foam_combined > 0.002) // GG: no foam asked for (SetWaterFoam 0), or none here, as over most of the open sea: its noise isn't worked out
	{
	foam_simplex += smoothstep(0, 0.8, noise_simplex_2D(foamP * 1 + GetTime()));
	foam_simplex += smoothstep(0, 0.8, noise_simplex_2D(foamP * 2 + GetTime()));
	foam_simplex += smoothstep(0, 0.8, noise_simplex_2D(foamP.yx * 4 - GetTime() * 2));
	foam_voronoi += smoothstep(0.5, 0.8, noise_voronoi(foamP * 1, GetTime()).x);
	foam_voronoi += smoothstep(0.5, 0.8, noise_voronoi(foamP * 2, GetTime()).x);
	foam_voronoi += smoothstep(0.5, 0.8, noise_voronoi(foamP * 4, GetTime()).x);
	}
	float foam = 0;
	foam += foam_voronoi * foam_simplex * foam_combined;
	foam += smoothstep(0.5, 0.6, saturate(foam_combined + 0.1));
	foam *= 2 * xOceanFoamAmount;
	foam = saturate(foam);
	surface.albedo = lerp(surface.albedo, 0.6, foam);
	surface.refraction.a *= 1 - foam;
	surface.refraction.a = saturate(surface.refraction.a + saturate(exp(-water_depth_diff * 4)));
#endif

	// GG BR-0039: DX11's composite with its water fog - color = lerp(fogged see-through, 0.5 x reflection, F * 0.5)
	// + sun specular (DX11 oceanSurfacePS "reflection *= 0.5" then "fresnel = surface.F * 0.5"; Water Bake's
	// "keep" term). indirect.specular is already reflection x F, so x 0.25 = DX11's 0.5 F x 0.5 R. Stock adds
	// F x reflection ON TOP of the full see-through, so at grazing angles the sky reflection drowns the water
	// colour - why the far water barely changed with the Water Base Color. The minimum fog is re-applied after
	// the stock shoreline term above (which lifts refraction.a to ~1 at the waterline), so Water Fog Minimum
	// tints right up to the shore as in DX11 and Water Bake. Not DX11: the lit colour keeps Wicked's own
	// lighting (full ambient x GI boost; DX11/Water Bake: sun/PI + 0.5 ambient), and with planar reflections
	// off the global probe reflection is kept at 0.25 (DX11 blended toward black there).
	[branch]
	if (gg_dx11_water)
	{
		surface.refraction.a = min(surface.refraction.a, saturate(1 - max(xOceanFogMinAmount, gg_wc_alpha)));
		const half3 keep = 1 - 0.5 * surface.F;
		surface.albedo *= keep;
		surface.refraction.rgb *= keep;
		lighting.indirect.specular *= 0.25;
	}

	ApplyLighting(surface, lighting, color);

	// GG (#316): the surface from under water: the sky and the shore, bent by the waves, within Snell's window (49 degrees round
	// straight up), and outside it the water's own colour mirrored; the fog between is underwaterCS's
	[branch]
	if (xOceanUnderWindow > 0 && GetCamera().position.y < xOceanWaterHeight && V.y < 0 && GetCamera().texture_refraction_index >= 0)
	{
		const half gg_window = (half)smoothstep(0.60, 0.74, abs(dot(V, surface.N)));
		const half3 gg_sky = bindless_textures[descriptor_index(GetCamera().texture_refraction_index)].SampleLevel(sampler_linear_mirror, ScreenCoord + surface.N.xz * 0.3, 0).rgb;
		color.rgb = lerp(lerp(color.rgb, gg_tint, 0.75), gg_sky, gg_window);
	}
	
	// Blend out at distance:
	color.a = saturate(1 - saturate(dist / GetCamera().z_far - 0.8) * 5.0); // fade will be on edge and inwards 20%
	
	ApplyAerialPerspective(ScreenCoord, surface.P, color);
	
	ApplyFog(dist, V, color);

	float2 gg_velocity = 0;
	{
		const float2 gg_clip = uv_to_clipspace(ScreenCoord);
		const float gg_depth = input.pos.z;
		float4 gg_prev = mul(GetCamera().reprojection, float4(gg_clip, gg_depth, 1)) * compute_lineardepth(gg_depth);
		// GG: where this point of the waves stood last frame (#283): the still surface's last place, as above, moved by the
		// wave's own move (a small offset, exact 100,000 units out, where an absolute position would not be)
		const float4 gg_still = gg_prev;
		gg_prev += mul(GetCamera().previous_view_projection, float4(input.gg_wavemove, 0));
		if (gg_prev.w > 0)
		{
			gg_prev.xy /= gg_prev.w;
			float2 gg_v = ((gg_prev.xy - GetCamera().temporalaa_jitter_prev) - (gg_clip - GetCamera().temporalaa_jitter)) * float2(0.5, -0.5);
			[branch]
			if ((GetFrame().gg_debugvis == 60 || GetFrame().gg_debugvis == 61) && gg_still.w > 0)
			{
				// GG: the waves' own motion alone, as visibility_velocityCS gives every other surface's under the same switch
				// (harness SET_TANGENTVIS 60, 61): the sea writes its velocity here, after that pass
				gg_v -= ((gg_still.xy / gg_still.w - GetCamera().temporalaa_jitter_prev) - (gg_clip - GetCamera().temporalaa_jitter)) * float2(0.5, -0.5);
			}
			gg_velocity = clamp(gg_v, -1, 1);
		}
	}

	// GG: tests (wi::gg_ocean_tintprobe): magenta where the water's light is over the probe's luminance, green under
	[branch]
	if (xOceanTintProbe > 0)
	{
		const half3 probed = xOceanTintProbeMode > 1.5 ? gg_light_direct : (xOceanTintProbeMode > 0.5 ? gg_light_sky : gg_light_sky + gg_light_direct);
		color = dot(probed, gg_lum) > xOceanTintProbe ? float4(3, 0, 3, 1) : float4(0, 3, 0, 1);
	}

	GGOceanOut gg_out;
	gg_out.color = saturateMediump(color);
	gg_out.velocity = float4(gg_velocity, 0, color.a);
	return gg_out;
}

