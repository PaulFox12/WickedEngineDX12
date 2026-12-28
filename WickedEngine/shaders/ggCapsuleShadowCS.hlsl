#include "globals.hlsli"
#include "ShaderInterop_Postprocess.h"

// GG (#311): the soft shadow a character leaves on what stands round it when no sun reaches it (under trees and roofs, overcast,
// at night), where a shadow map has none to give. Each character near is a dozen capsules fitted to its bones (GG_SetCapsuleBones);
// each pixel close to one asks how much of a wide cone of the sky's light, leaning a little away from the sun, they cover, and the
// AO is multiplied by it, so every surface that reads the AO takes it. Wicked's own capsule shadows (capsuleShadowHF.hlsli, after
// Oat and Sander, and Jimenez) run in the object shader over the light tiles, and only for its own humanoids

RWTexture2D<unorm float> output : register(u0);

float gg_cap_cover(float cos1, float r2, float cosdist)
{
	const float r1 = acos(clamp(cos1, -1, 1));
	const float d = acos(clamp(cosdist, -1, 1));
	const float cos2 = cos(r2);
	if (min(r1, r2) <= max(r1, r2) - d)
		return 1 - max(cos1, cos2);
	if (r1 + r2 <= d)
		return 0;
	const float delta = abs(r1 - r2);
	const float x = 1 - saturate((d - delta) / max(r1 + r2 - delta, 0.0001));
	return x * x * (3 - 2 * x) * (1 - max(cos1, cos2));
}

float3 gg_view_position(uint2 pixel, float2 size_rcp, float2 scale, float2 shift, float z_far)
{
	const float2 uv = (pixel + 0.5) * size_rcp;
	const float z = texture_lineardepth.SampleLevel(sampler_point_clamp, uv, 0) * z_far;
	return float3((float2(uv.x * 2 - 1, 1 - uv.y * 2) - shift) * z / scale, z);
}

[numthreads(POSTPROCESS_BLOCKSIZE, POSTPROCESS_BLOCKSIZE, 1)]
void main(uint3 DTid : SV_DispatchThreadID)
{
	const uint2 pixel = DTid.xy + ggcap_from;
	if (any(pixel >= ggcap_size))
		return;
	const float2 size_rcp = rcp((float2)ggcap_size);
	const float z_far = GetCamera().z_far;
	const float4x4 projection = GetCamera().projection;
	const float2 scale = float2(projection[0][0], projection[1][1]);
	const float2 shift = float2(projection[0][2], projection[1][2]);
	const float3 P = gg_view_position(pixel, size_rcp, scale, shift, z_far);

	uint near = 0;
	for (uint i = 0; i < ggcap_count; ++i)
	{
		const float3 away = P - ggcap_character[i].xyz;
		near |= dot(away, away) < sqr(ggcap_character[i].w) ? 1u << i : 0;
	}
	if (near == 0)
		return;

	// the surface's way, by the nearer neighbour on each side
	const float3 r = gg_view_position(min(pixel + uint2(1, 0), ggcap_size - 1), size_rcp, scale, shift, z_far) - P;
	const float3 l = P - gg_view_position(uint2(max(1, pixel.x) - 1, pixel.y), size_rcp, scale, shift, z_far);
	const float3 b = gg_view_position(min(pixel + uint2(0, 1), ggcap_size - 1), size_rcp, scale, shift, z_far) - P;
	const float3 t = P - gg_view_position(uint2(pixel.x, max(1, pixel.y) - 1), size_rcp, scale, shift, z_far);
	const float3 across = abs(r.z) < abs(l.z) ? r : l;
	const float3 down = abs(b.z) < abs(t.z) ? b : t;
	const float3 N = normalize(cross(across, down));

	const float3 axis = ggcap_axis.xyz;
	const float open = 1 - cos(ggcap_axis.w);
	float light = 1;
	while (near != 0)
	{
		const uint who = firstbitlow(near);
		near &= near - 1;
		const float4 sphere = ggcap_character[who];
		const uint first = who * GG_CAPSULE_BONES;
		float seen = 1;
		for (uint c = first; c < first + GG_CAPSULE_BONES; ++c)
		{
			const float4 A = ggcap_a[c];
			if (A.w <= 0)
				continue;
			const float3 L0 = A.xyz - P;
			const float3 Ld = ggcap_b[c].xyz - A.xyz;
			const float a = dot(axis, Ld);
			const float at = saturate(dot(L0, a * axis - Ld) / max(dot(Ld, Ld) - a * a, 0.0001));
			const float3 to = L0 + at * Ld;
			const float len2 = max(dot(to, to), 0.0001);
			const float3 dir = to * rsqrt(len2);
			// what lies behind the surface casts nothing on it: a limb none on its own skin
			const float front = saturate(dot(dir, N) * 3 - 0.15);
			const float cos1 = sqrt(len2 / (A.w * A.w + len2));
			seen *= 1 - front * saturate(gg_cap_cover(cos1, ggcap_axis.w, dot(dir, axis)) / open);
		}
		// gone toward the end of its reach, and with the distance from the eye
		const float3 off = P - sphere.xyz;
		const float reach = saturate(2 - 2 * length(off) / sphere.w);
		light *= 1 - (1 - seen) * reach * ggcap_b[first].w * ggcap_strength;
	}
	output[pixel] = output[pixel] * light;
}
