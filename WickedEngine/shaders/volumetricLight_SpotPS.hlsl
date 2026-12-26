#define TRANSPARENT_SHADOWMAP_SECONDARY_DEPTH_CHECK // fix the lack of depth testing
#define DISABLE_SOFT_SHADOWMAP
#include "volumetricLightHF.hlsli"
#include "fogHF.hlsli"
#include "oceanSurfaceHF.hlsli"

// https://github.com/dong-zhan/ray-tracer/blob/master/ray%20cone%20intersect.hlsl
//p: ray o
//v: ray dir
//pa: cone apex
//va: cone dir
//sina2: sin(half apex angle) squared
//cosa2 : cos(half apex angle) squared
bool intersectInfiniteCone(float3 p, float3 v, float3 pa, float3 va, float sina2, float cosa2, out float tnear, out float tfar)
{
	tnear = 0;
	tfar = 0;

	float3 dp = p - pa;
	float vva = dot(v, va);
	float dpva = dot(dp, va);
	
	float3 v_vvava = v - vva * va;
	float3 dpvava = dp - dot(dp, va) * va;

	float A = cosa2 * dot(v_vvava, v_vvava) - sina2 * vva * vva;
	float B = 2 * cosa2 * dot(v_vvava, dpvava) - 2 * sina2 * vva * dpva;
	float C = cosa2 * dot(dpvava, dpvava) - sina2 * dpva * dpva;

	float disc = B*B - 4 * A*C;
	if (disc < 0.0001)
		return false;

	float sqrtDisc = sqrt(disc);
	tnear = (-B - sqrtDisc) / (2*A);
	tfar = (-B + sqrtDisc) / (2*A);
	return true;
}

float4 main(VertexToPixel input) : SV_TARGET
{
	ShaderEntity light = load_entity(spotlights().first_item() + (uint)g_xColor.x);

	float2 ScreenCoord = input.pos2D.xy / input.pos2D.w * float2(0.5, -0.5) + 0.5;
	float4 depths = texture_depth.GatherRed(sampler_point_clamp, ScreenCoord);
	// GG: the sample the linear depth's mip 1 keeps, by which the composite lays this on (volumetricLight_DirectionalPS): the
	// nearest of the four gave the sky beside a wire the wire's short march
	float depth = (GetFrame().options & OPTION_BIT_GG_BEAM_DEPTH) ? max(input.pos.z, texture_depth[uint2(input.pos.xy) * 2]) : max(input.pos.z, max(depths.x, max(depths.y, max(depths.z, depths.w))));
	float3 P = reconstruct_position(ScreenCoord, depth);
	float3 nearP = GetCamera().frustum_corners.screen_to_nearplane(ScreenCoord);
	float3 V = nearP - P; // ortho support
	float cameraDistance = length(V);
	V /= cameraDistance;

	// Fix for ocean: because ocean is not in linear depth, we trace it instead
	const ShaderOcean ocean = GetWeather().ocean;
	if(ocean.IsValid() && V.y > 0)
	{
		float3 ocean_surface_pos = intersectPlaneClampInfinite(GetCamera().position, V, float3(0, 1, 0), ocean.water_height);
		float dist = distance(ocean_surface_pos, GetCamera().position);
		if(dist < cameraDistance)
		{
			P = ocean_surface_pos;
			cameraDistance = dist;
		}
	}

	// GG: the march only where the view ray is inside the light's reach (its range sphere), from the sphere's near side or
	// the camera to the nearer of the scene and the sphere's far side, and summed by length over the range rather than
	// averaged over the ray: averaged, a pixel's light hung on how far its ray ran past the light, and at GG's scale that
	// left hard steps where the ground left the reach and at every depth edge, and a haze over the whole street; summed, a
	// ray through more of the lit air gets more of it and one that grazes it a little
	const float range = light.GetRange();
	// GG: the beam's tip set back behind the light along its aim (g_xColor.w: the camera outside the cone in the sign, 1 + the
	// setback in the size): a lamp's light sits under its bulb, and the beam, its reach and its cone leave the bulb
	const float3 beamPos = light.position + light.GetDirection() * max(0, abs(g_xColor.w) - 1);
	const float3 rayDir = -V;
	const float3 oc = nearP - beamPos;
	const float b = dot(oc, rayDir);
	const float h = b * b - (dot(oc, oc) - range * range);
	if (h <= 0)
		return float4(0, 0, 0, 1);
	float tNear = max(0, -b - sqrt(h));
	float tFar = min(cameraDistance, -b + sqrt(h));

	if(g_xColor.w > 0)
	{
		// If camera is outside light volume, do a cone trace to determine closest point on cone:
		float tnear = 0;
		float tfar = 0;
		float2 sina2_cosa2 = unpack_half2(asuint(g_xColor.z));
		if (intersectInfiniteCone(GetCamera().position, -V, beamPos, light.GetDirection(), sina2_cosa2.x, sina2_cosa2.y, tnear, tfar))
		{
			tNear = max(tNear, tnear); // GG: the later of the reach's and the cone's near sides
			//return float4(1,0,0,1);
			// GG: and the earlier of the reach's and the cone's far sides where the ray crosses the cone's lit side and leaves it
			// (A > 0, both crossings ahead of the tip): with the far side of the reach alone the 16 samples spread over the
			// air behind the cone too, and near the tip, a few units across, none fell inside it (the gap under the bulb)
			const float3 gg_va = light.GetDirection();
			const float gg_vva = dot(-V, gg_va);
			const float3 gg_perp = -V - gg_vva * gg_va;
			const float gg_A = sina2_cosa2.y * dot(gg_perp, gg_perp) - sina2_cosa2.x * gg_vva * gg_vva;
			const float gg_s = dot(GetCamera().position - beamPos, gg_va);
			const float gg_t0 = min(tnear, tfar);
			const float gg_t1 = max(tnear, tfar);
			if (gg_A > 0 && gg_s + gg_t0 * gg_vva > 0 && gg_s + gg_t1 * gg_vva > 0)
			{
				tFar = min(tFar, gg_t1);
			}
		}
	}

	// GG: g_xColor.y packs the boost and the beam's end (a share of the range, 0 none): the march kept on the tip's side of a
	// plane across the aim that far from the tip, where the beam meets what it shines on (a lamp on a bridge's deck: its own
	// shadow map stops it only when it casts one)
	const float2 boost_cut = unpack_half2(asuint(g_xColor.y));
	[branch]
	if (boost_cut.y > 0)
	{
		const float cut = boost_cut.y * range;
		// along the aim from the tip: s(t) = s0 - t * k, kept at or under cut
		const float s0 = dot(beamPos - nearP, light.GetDirection());
		const float k = dot(rayDir, light.GetDirection());
		if (abs(k) < 0.00001)
		{
			if (s0 > cut)
				return float4(0, 0, 0, 1);
		}
		else if (k > 0)
		{
			tNear = max(tNear, (s0 - cut) / k);
		}
		else
		{
			tFar = min(tFar, (s0 - cut) / k);
		}
	}
	if (tFar <= tNear)
		return float4(0, 0, 0, 1);

	float marchedDistance = 0;
	half3 accumulation = 0;

	const uint sampleCount = 16;
	const float stepSize = (tFar - tNear) / sampleCount;

	// dither ray start to help with undersampling (from the far end toward the camera):
	P = nearP + rayDir * tFar + V * stepSize * dither(input.pos.xy);
	
	const uint maskTex = light.GetTextureIndex();

	// GG: the beam's own cone (g_xColor.z: sin and cos squared of its half angle, a share of the light's, gg_volumetric_cone),
	// its light fading from its axis to its edge so no hard edge shows in the air
	const float beamCos = sqrt(unpack_half2(asuint(g_xColor.z)).y);
	const float beamAngle = max(acos(saturate(beamCos)), 0.001);

	// Perform ray marching to integrate light volume along view ray:
	[loop]
	for (uint i = 0; i < sampleCount; ++i)
	{
		float3 L = beamPos - P;
		// GG: the distance and range in full floats: at GG's scale a light's range squared (1,000 units: 1,000,000) and any
		// distance squared past 256 units overflow a half where a GPU keeps min16float at 16 bits
		const float dist2 = dot(L, L);
		const float dist = sqrt(dist2);
		L /= dist;

		const float beamFactor = dot(L, light.GetDirection());
		const half spot_factor = beamFactor;

		[branch]
		if (beamFactor > beamCos)
		{
			const float range2 = range * range;
			half3 attenuation = attenuation_spotlight(dist2, range, range2, spot_factor, light.GetAngleScale(), light.GetAngleOffset());
			const float beamEdge = saturate(1 - acos(saturate(beamFactor)) / beamAngle);
			attenuation *= (half)(beamEdge * beamEdge * (3 - 2 * beamEdge));

			[branch]
			if (light.IsCastingShadow() && (light.GetFlags() & ENTITY_FLAG_LIGHT_SPOT_RIMSHADOW))
			{
				attenuation *= shadow_spot_rim(light, P, input.pos.xy); // GGMAX 2026-12-09: wide spot = centre + 4 rim maps (shadowHF.hlsli)
			}
			else if (light.IsCastingShadow())
			{
				float4 shadow_pos = mul(load_entitymatrix(light.GetMatrixIndex() + 0), float4(P, 1));
				shadow_pos.xyz /= shadow_pos.w;
				float2 shadow_uv = shadow_pos.xy * float2(0.5f, -0.5f) + float2(0.5f, 0.5f);
				[branch]
				if (is_saturated(shadow_uv))
				{
					attenuation *= shadow_2D(light, shadow_pos.z, shadow_uv.xy, 0, input.pos.xy);
				}
			}
			
			[branch]
			if (maskTex > 0)
			{
				float4 shadow_pos = mul(load_entitymatrix(light.GetMatrixIndex() + 0), float4(P, 1));
				shadow_pos.xyz /= shadow_pos.w;
				float2 shadow_uv = shadow_pos.xy * float2(0.5f, -0.5f) + float2(0.5f, 0.5f);
				half4 mask = bindless_textures_half4[descriptor_index(maskTex)].Sample(sampler_linear_clamp, shadow_uv);
				attenuation *= mask.rgb * mask.a;
			}

			// Evaluate sample height for exponential fog calculation, given 0 for V:
			attenuation *= boost_cut.x + GetFogAmount(tFar - marchedDistance, P, 0);
			attenuation *= ComputeScattering(saturate(dot(L, -V)));

			accumulation += attenuation;
		}

		marchedDistance += stepSize;
		P = P + V * stepSize;
	}

	accumulation *= (half)(stepSize / range); // GG: summed by length over the range (see above)
	// GG: the beam faded in or out as it gains or loses its slot (gg_volumetric_fade), carried in the index's fraction, half at full
	accumulation *= (half)saturate(frac(g_xColor.x) * 2.0);

	return saturateMediump(max(0, half4(accumulation * light.GetColor().rgb, 1)));
}
