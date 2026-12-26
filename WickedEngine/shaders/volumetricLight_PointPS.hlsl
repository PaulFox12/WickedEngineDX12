#define TRANSPARENT_SHADOWMAP_SECONDARY_DEPTH_CHECK // fix the lack of depth testing
#define DISABLE_SOFT_SHADOWMAP
#include "volumetricLightHF.hlsli"
#include "fogHF.hlsli"
#include "oceanSurfaceHF.hlsli"

float4 main(VertexToPixel input) : SV_TARGET
{
	ShaderEntity light = load_entity(pointlights().first_item() + (uint)g_xColor.x);

	float2 ScreenCoord = input.pos2D.xy / input.pos2D.w * float2(0.5, -0.5) + 0.5;
	float4 depths = texture_depth.GatherRed(sampler_point_clamp, ScreenCoord);
	// GG: the sample the linear depth's mip 1 keeps, by which the composite lays this on (volumetricLight_DirectionalPS): the
	// nearest of the four gave the sky beside a wire the wire's short march
	float depth = (GetFrame().options & OPTION_BIT_GG_BEAM_DEPTH) ? max(input.pos.z, texture_depth[uint2(input.pos.xy) * 2]) : max(input.pos.z, max(depths.x, max(depths.y, max(depths.z, depths.w))));
	float3 P = reconstruct_position(ScreenCoord, depth);
	const float3 nearP = GetCamera().frustum_corners.screen_to_nearplane(ScreenCoord);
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
	// averaged over the ray: averaged, a pixel's light hung on how far its ray ran past the light, and at GG's scale (a
	// street lamp's 1,000 unit reach) that left hard steps where the ground left the sphere and at every depth edge, and a
	// haze over the whole street; summed, a ray through more of the lit air gets more of it and one that grazes it a little
	const float range = light.GetRange();
	const float3 rayDir = -V;
	const float3 oc = nearP - light.position;
	const float b = dot(oc, rayDir);
	const float h = b * b - (dot(oc, oc) - range * range);
	if (h <= 0)
		return float4(0, 0, 0, 1);
	const float tNear = max(0, -b - sqrt(h));
	const float tFar = min(cameraDistance, -b + sqrt(h));
	if (tFar <= tNear)
		return float4(0, 0, 0, 1);

	float marchedDistance = 0;
	half3 accumulation = 0;

	const uint sampleCount = 16;
	const float stepSize = (tFar - tNear) / sampleCount;

	// dither ray start to help with undersampling (from the far end toward the camera):
	P = nearP + rayDir * tFar + V * stepSize * dither(input.pos.xy);
	
	const uint maskTex = light.GetTextureIndex();

	// Perform ray marching to integrate light volume along view ray:
	[loop]
	for(uint i = 0; i < sampleCount; ++i)
	{
		float3 L = light.position - P;
		const float3 Lunnormalized = L;
		// GG: the distance and range in full floats: at GG's scale a light's range squared (1,000 units: 1,000,000) and any
		// distance squared past 256 units overflow a half where a GPU keeps min16float at 16 bits
		const float dist2 = dot(L, L);
		const float dist = sqrt(dist2);
		L /= dist;

		const float range2 = range * range;
		half3 attenuation = attenuation_pointlight(dist2, range, range2);

		[branch]
		if (light.IsCastingShadow())
		{
			attenuation *= shadow_cube(light, Lunnormalized, input.pos.xy);
		}
		
		[branch]
		if (maskTex > 0)
		{
			half4 mask = bindless_cubemaps_half4[descriptor_index(maskTex)].Sample(sampler_linear_clamp, -Lunnormalized);
			attenuation *= mask.rgb * mask.a;
		}

		// Evaluate sample height for height fog calculation, given 0 for V:
		attenuation *= (half)g_xColor.y + GetFogAmount(tFar - marchedDistance, P, 0);
		attenuation *= ComputeScattering(saturate(dot(L, -V)));
		
		accumulation += attenuation;

		marchedDistance += stepSize;
		P = P + V * stepSize;
	}

	accumulation *= (half)(stepSize / range); // GG: summed by length over the range (see above)
	// GG: the beam faded in or out as it gains or loses its slot (gg_volumetric_fade), carried in the index's fraction, half at full
	accumulation *= (half)saturate(frac(g_xColor.x) * 2.0);

	return saturateMediump(max(0, half4(accumulation * light.GetColor().rgb, 1)));
}
