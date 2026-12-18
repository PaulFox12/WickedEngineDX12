#define TRANSPARENT_SHADOWMAP_SECONDARY_DEPTH_CHECK // as the sun's volumetric light: no depth test of its own
#define DISABLE_SOFT_SHADOWMAP
#include "volumetricLightHF.hlsli"
#include "volumetricCloudsHF.hlsli"
#include "ggFroxelFogHF.hlsli"

// GG (#263): each froxel's light scattered toward the eye and its density (with the temporal reuse, at a jittered place and
// blended with the last frame's grid reprojected). At its centre: the fog's own density (past its start, thinned with height
// as the height fog), the near haze's and the local volumes' (stage 2); the sun through its cascades (one shadow tap, or four
// spread over the froxel), its colour through the sky and the phase toward the eye; the point and spot lights the frame took
// (stage 2), through their shadows where they hold a slot; the volumes' share of the sky's ambient. rgb the light a unit of
// depth gives (per 1,000 units), a the density past the fog's own (per 1,000 units): the integration takes the fog's own
// again at the froxel's centre, and the rest dims the scene behind it (the fog's own the scene's fog already applies)

RWTexture3D<float4> output : register(u0);
Texture3D<float4> input_history : register(t0); // the last frame's grid (GG_FROXEL_FLAG_TEMPORAL)

// stage 2: the lights and volumes that reach this group's slab of froxels, culled once a group
groupshared uint gs_volumes[GG_FROXEL_MAX_VOLUMES];
groupshared uint gs_volume_count;
groupshared uint gs_lights[GG_FROXEL_MAX_LIGHTS];
groupshared uint gs_light_count;

// a volume's billows: value noise on an integer hash (world coordinates run past 100,000)
inline float ggFroxelHash3(int3 c)
{
	uint h = (uint)c.x * 0x8da6b343u ^ (uint)c.y * 0xd8163841u ^ (uint)c.z * 0xcb1ab31fu;
	h ^= h >> 13;
	h *= 0x5bd1e995u;
	h ^= h >> 15;
	return (h & 0xFFFFFFu) / 16777215.0;
}
inline float ggFroxelNoise3(float3 q)
{
	const float3 i = floor(q);
	float3 f = q - i;
	f = f * f * (3 - 2 * f);
	const int3 c = (int3)i;
	const float a = lerp(lerp(ggFroxelHash3(c), ggFroxelHash3(c + int3(1, 0, 0)), f.x), lerp(ggFroxelHash3(c + int3(0, 1, 0)), ggFroxelHash3(c + int3(1, 1, 0)), f.x), f.y);
	const float b = lerp(lerp(ggFroxelHash3(c + int3(0, 0, 1)), ggFroxelHash3(c + int3(1, 0, 1)), f.x), lerp(ggFroxelHash3(c + int3(0, 1, 1)), ggFroxelHash3(c + int3(1, 1, 1)), f.x), f.y);
	return lerp(a, b, f.z);
}

inline GGFroxelVolume ggFroxelLoadVolume(uint i)
{
	return bindless_buffers[descriptor_index(froxel_volumes_buffer)].Load<GGFroxelVolume>(froxel_volumes_offset + i * sizeof(GGFroxelVolume));
}

// a light in the list: its entity, false when it is not in the frame's array
inline bool ggFroxelLoadLight(uint i, out ShaderEntity light, out bool spot)
{
	const uint packed = bindless_buffers[descriptor_index(froxel_lights_buffer)].Load<uint>(froxel_lights_offset + i * 4);
	spot = (packed >> 31u) != 0;
	const uint index = packed & 0x7FFFFFFFu;
	ShaderEntityIterator iter;
	iter.value = spot ? GetFrame().spotlights : GetFrame().pointlights;
	light = (ShaderEntity)0;
	if (index >= iter.item_count())
		return false;
	light = load_entity(iter.first_item() + index);
	return true;
}

[numthreads(GG_FROXEL_BLOCKSIZE, GG_FROXEL_BLOCKSIZE, 1)]
void main(uint3 DTid : SV_DispatchThreadID, uint3 Gid : SV_GroupID, uint groupIndex : SV_GroupIndex)
{
	const bool inside = all(DTid < froxel_grid);
	const float3 eye = GetCamera().position;

	// stage 2's culling: the group's slab (8 x 8 columns, one slice) bounded by a sphere about the eye, each volume and light
	// tested by one thread against it
	const bool anyLocal = (froxel_flags & (GG_FROXEL_FLAG_LIGHTS | GG_FROXEL_FLAG_VOLUMES)) != 0;
	[branch]
	if (anyLocal)
	{
		if (groupIndex == 0)
		{
			gs_volume_count = 0;
			gs_light_count = 0;
		}
		GroupMemoryBarrierWithGroupSync();

		const float2 px = GG_FROXEL_TILE * GetCamera().internal_resolution_rcp;
		const float2 uv0 = Gid.xy * GG_FROXEL_BLOCKSIZE * px;
		const float2 uv1 = min(Gid.xy * GG_FROXEL_BLOCKSIZE + GG_FROXEL_BLOCKSIZE, froxel_grid.xy) * px;
		const float za = ggFroxelEdgeZ(Gid.z);
		const float zb = ggFroxelEdgeZ(Gid.z + 1);
		const float3 r00 = ggFroxelRay(uv0);
		const float3 r10 = ggFroxelRay(float2(uv1.x, uv0.y));
		const float3 r01 = ggFroxelRay(float2(uv0.x, uv1.y));
		const float3 r11 = ggFroxelRay(uv1);
		const float3 slabCentre = (r00 + r10 + r01 + r11) * (0.125 * (za + zb));
		float slabRadius = 0;
		slabRadius = max(slabRadius, length(r00 * za - slabCentre));
		slabRadius = max(slabRadius, length(r10 * za - slabCentre));
		slabRadius = max(slabRadius, length(r01 * za - slabCentre));
		slabRadius = max(slabRadius, length(r11 * za - slabCentre));
		slabRadius = max(slabRadius, length(r00 * zb - slabCentre));
		slabRadius = max(slabRadius, length(r10 * zb - slabCentre));
		slabRadius = max(slabRadius, length(r01 * zb - slabCentre));
		slabRadius = max(slabRadius, length(r11 * zb - slabCentre));

		if ((froxel_flags & GG_FROXEL_FLAG_VOLUMES) && groupIndex < froxel_volume_count)
		{
			const GGFroxelVolume v = ggFroxelLoadVolume(groupIndex);
			const float reach = max(v.radius, v.height);
			if (v.density > 0 && length(v.centre - slabCentre) < slabRadius + reach)
			{
				uint slot;
				InterlockedAdd(gs_volume_count, 1u, slot);
				gs_volumes[slot] = groupIndex;
			}
		}
		if ((froxel_flags & GG_FROXEL_FLAG_LIGHTS) && groupIndex < froxel_light_count)
		{
			ShaderEntity light;
			bool spot;
			if (ggFroxelLoadLight(groupIndex, light, spot) && length((light.position - eye) - slabCentre) < slabRadius + light.GetRange())
			{
				uint slot;
				InterlockedAdd(gs_light_count, 1u, slot);
				gs_lights[slot] = groupIndex;
			}
		}
		GroupMemoryBarrierWithGroupSync();
	}

	if (!inside)
		return;

	// with the temporal reuse the sample is jittered inside the froxel, a new place each frame, and the history taken at the
	// froxel's centre as the last frame saw it
	const bool temporal = (froxel_flags & GG_FROXEL_FLAG_TEMPORAL) != 0;
	const float3 jitter = temporal ? froxel_jitter : 0;
	const float2 uv = (DTid.xy + 0.5 + jitter.xy) * GG_FROXEL_TILE * GetCamera().internal_resolution_rcp;
	const float3 ray = ggFroxelRay(uv);
	const float rayLength = length(ray);
	const float3 V = ray / rayLength;
	const float z0 = ggFroxelEdgeZ(DTid.z);
	const float z1 = ggFroxelEdgeZ(DTid.z + 1);
	const float zc = ggFroxelEdgeZ(DTid.z + 0.5 + jitter.z);
	const float3 Prel = ray * zc;
	const float3 P = eye + Prel;

	const float sigmaFog = ggFroxelFogSigma(zc * rayLength, P.y);
	const float sigmaMedium = ggFroxelMediumSigma(P.y);

	// the volumes: each thins from its middle to nothing at its edge (an ellipsoid, its height scaled to its radius)
	float sigmaVolumes = 0;
	float3 scatterVolumes = 0;
	float3 ambientVolumes = 0;
	if (anyLocal)
	{
		for (uint iv = 0; iv < gs_volume_count; ++iv)
		{
			const GGFroxelVolume v = ggFroxelLoadVolume(gs_volumes[iv]);
			float3 d = Prel - v.centre;
			// its billows: two octaves of noise about a third of its radius across, rising slowly, thinning and thickening
			// it and breaking its edge
			float gg_n = 0.5;
			[branch]
			if (v.billow > 0)
			{
				const float3 q = d / max(v.radius * 0.35, 1.0) - float3(0, GetTime() * 0.12, 0);
				gg_n = ggFroxelNoise3(q) * 0.65 + ggFroxelNoise3(q * 2.3 + 7.1) * 0.35;
			}
			d.y *= v.radius / max(v.height, 1.0);
			const float r = length(d) / max(v.radius, 1.0) * (1 + v.billow * 0.4 * (0.5 - gg_n));
			float k = saturate((1 - r) / max(v.soft, 0.001));
			k = k * k * (3 - 2 * k);
			const float s = v.density * k * max(0.0, 1 + v.billow * (2.4 * gg_n - 1.2));
			sigmaVolumes += s;
			scatterVolumes += s * v.tint;
			ambientVolumes += s * v.tint * v.ambient;
		}
	}

	// what scatters light: the fog and haze white, the volumes by their tint
	const float3 scatter = (sigmaFog + sigmaMedium) + scatterVolumes;
	const float sigmaExtra = sigmaMedium + sigmaVolumes;

	float3 light = 0;
	[branch]
	if ((froxel_flags & GG_FROXEL_FLAG_SUN) && any(scatter > 0))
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
		light = froxel_intensity * froxel_albedo * scatter * radiance * shadow * ggFroxelPhase(dot(L, V));
	}

	if (anyLocal)
	{
		// what the lights scatter from: the volumes alone, or the fog and haze too (GG_FROXEL_FLAG_LIGHTS_FOG)
		const float3 scatterLights = (froxel_flags & GG_FROXEL_FLAG_LIGHTS_FOG) ? scatter : scatterVolumes;
		// the point and spot lights that reach this group: their falloff and cone as the surfaces have them, their shadow where
		// they hold a slot (faded in as the surfaces' is, by the colour's alpha)
		for (uint il = 0; il < gs_light_count; ++il)
		{
			ShaderEntity lightEntity;
			bool spot;
			if (!ggFroxelLoadLight(gs_lights[il], lightEntity, spot))
				continue;
			const float3 Lunnormalized = lightEntity.position - P;
			const float dist2 = dot(Lunnormalized, Lunnormalized);
			const float range = lightEntity.GetRange();
			const float range2 = range * range;
			if (dist2 > range2)
				continue;
			const float3 L = Lunnormalized * rsqrt(max(dist2, 1e-4));
			half attenuation;
			half3 shadow = 1;
			if (spot)
			{
				const half spot_factor = dot(L, lightEntity.GetDirection());
				if (spot_factor < lightEntity.GetConeAngleCos())
					continue;
				attenuation = attenuation_spotlight(dist2, range, range2, spot_factor, lightEntity.GetAngleScale(), lightEntity.GetAngleOffset());
				[branch]
				if (lightEntity.IsCastingShadow())
				{
					[branch]
					if (lightEntity.GetFlags() & ENTITY_FLAG_LIGHT_SPOT_RIMSHADOW)
					{
						shadow = shadow_spot_rim(lightEntity, P, DTid.xy);
					}
					else
					{
						float4 shadow_pos = mul(load_entitymatrix(lightEntity.GetMatrixIndex() + 0), float4(P, 1));
						shadow_pos.xyz /= shadow_pos.w;
						const float2 shadow_uv = clipspace_to_uv(shadow_pos.xy);
						[branch]
						if (is_saturated(shadow_uv))
						{
							shadow = shadow_2D(lightEntity, shadow_pos.z, shadow_uv, 0, DTid.xy);
						}
					}
					shadow = lerp((half3)1, shadow, (half)lightEntity.GetColor().a);
				}
			}
			else
			{
				attenuation = attenuation_pointlight(dist2, range, range2);
				[branch]
				if (lightEntity.IsCastingShadow())
				{
					shadow = lerp((half3)1, shadow_cube(lightEntity, Lunnormalized, DTid.xy), (half)lightEntity.GetColor().a);
				}
			}
			light += froxel_light_boost * froxel_albedo * scatterLights * lightEntity.GetColor().rgb * attenuation * shadow * ggFroxelPhase(dot(L, V));
		}

		// the sky's ambient, scattered evenly by the volumes alone (the fog's own colour carries the rest)
		light += froxel_ambient * froxel_albedo * ambientVolumes * GetAmbientColor();
	}

	if (froxel_flags & GG_FROXEL_FLAG_DEBUG)
	{
		light = sigmaFog + sigmaExtra;
	}

	float4 result = float4(max(0, light), sigmaExtra);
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
