#define TRANSPARENT_SHADOWMAP_SECONDARY_DEPTH_CHECK // fix the lack of depth testing
#define DISABLE_SOFT_SHADOWMAP
#include "volumetricLightHF.hlsli"
#include "fogHF.hlsli"
#include "oceanSurfaceHF.hlsli"

float4 main(VertexToPixel input) : SV_TARGET
{
	//return float4(1,0,0,1);
	ShaderEntity light = load_entity(rectlights().first_item() + (uint)g_xColor.x);

	float2 ScreenCoord = input.pos2D.xy / input.pos2D.w * float2(0.5, -0.5) + 0.5;
	float4 depths = texture_depth.GatherRed(sampler_point_clamp, ScreenCoord);
	// GG: the sample the linear depth's mip 1 keeps, by which the composite lays this on (as volumetricLight_PointPS)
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

	half3 accumulation = 0;

	const uint maskTex = light.GetTextureIndex();
	
	const half4 quaternion = light.GetQuaternion();
	const half3 right = rotate_vector(half3(1, 0, 0), quaternion);
	const half3 up = rotate_vector(half3(0, 1, 0), quaternion);
	const half3 forward = cross(up, right);
	const half light_length = max(0.01, light.GetLength());
	const half light_height = max(0.01, light.GetHeight());

	// GG: the march only where the view ray is inside the light's reach and before its face, summed by length over the range (as
	// volumetricLight_PointPS): over the whole ray a sign a few units deep fell between two samples
	// GG: the glow is all in the near part of the reach, so the march and the volume drawn (DrawVolumeLights) keep to that
	const float reach = light.GetRange();
	const float range = max(reach * 0.6, min(reach, light_length * 0.5 + 60));
	const float3 rayDir = -V;
	const float3 oc = nearP - light.position;
	const float b = dot(oc, rayDir);
	const float h = b * b - (dot(oc, oc) - range * range);
	if (h <= 0)
		return float4(0, 0, 0, 1);
	float tNear = max(0, -b - sqrt(h));
	float tFar = min(cameraDistance, -b + sqrt(h));
	const float before = dot(oc, (float3)forward), along = dot(rayDir, (float3)forward);
	if (along > 0.0001)
		tNear = max(tNear, -before / along);
	else if (along < -0.0001)
		tFar = min(tFar, -before / along);
	else if (before <= 0)
		return float4(0, 0, 0, 1);
	if (tFar <= tNear)
		return float4(0, 0, 0, 1);
	const uint sampleCount = 10;
	const float stepSize = (tFar - tNear) / sampleCount;
	P = nearP + rayDir * tFar + V * stepSize * dither(input.pos.xy);

	// Perform ray marching to integrate light volume along view ray:
	[loop]
	for (uint i = 0; i < sampleCount; ++i)
	{
		float3 L = light.position - P;
		const float3 Lunnormalized = L;
		const float dist2 = dot(L, L); // GG: full floats, as the point light's: squared units overflow a half
		const float dist = sqrt(dist2);
		L /= max(dist, 0.001);

		half3 attenuation = sqr(saturate(1 - dist2 / (range * range)));

		// GG: the panel's light there in closed form, from the nearest place on it, in place of its solid angle by four arc cosines a
		// step (fitted to it: within a fifth where the glow is seen)
		const float3 fromLight = P - light.position;
		const float3 toP = fromLight - (float3)right * clamp(dot(fromLight, (float3)right), -light_length * 0.5, light_length * 0.5) - (float3)up * clamp(dot(fromLight, (float3)up), -light_height * 0.5, light_height * 0.5);
		const float near2 = max(dot(toP, toP), 0.01);
		const float near1 = sqrt(near2);
		const float area = min((float)light_length, near1 * 3) * min((float)light_height, near1 * 3);
		attenuation *= 1.1 * saturate(area * saturate(dot(toP, (float3)forward) / near1) / (near2 + area * 0.16)) * near2 / (near2 + area * 0.5);
		
		[branch]
		if (light.IsCastingShadow())
		{
			float4 shadow_pos = mul(load_entitymatrix(light.GetMatrixIndex() + 0), float4(P, 1));
			shadow_pos.xyz /= shadow_pos.w;
			float2 shadow_uv = clipspace_to_uv(shadow_pos.xy);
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

		attenuation *= ComputeScattering(saturate(dot(L, -V)));

		accumulation += attenuation;

		P = P + V * stepSize;
	}

	// GG: how thick the mist is where the light stands comes with its boost (WickedCall_SetSignLight)
	accumulation *= (half)(g_xColor.y * stepSize / reach);

	return saturateMediump(max(0, half4(accumulation * light.GetColor().rgb, 1)));
}
