#include "globals.hlsli"
#include "ShaderInterop_Postprocess.h"

// GG (#309): contact shadows, the sun's small shadow where a thing meets what it stands on (a sole, a wheel, a crate, a blade of
// grass), which the shadow maps are too coarse to hold: a few steps from each pixel toward the sun through the depth buffer, in
// world units. The sun alone, at full resolution, into the first slice of the shadow mask the object, grass and tree shaders
// read. No normals needed, so the surface pass stays off when nothing else wants it. In place of Wicked's screenspaceshadowCS
// (every light, 16 slices, half resolution)
// params0: range, steps, thickness of what casts, bias. params1.x: the distance it is gone by

PUSHCONSTANT(postprocess, PostProcess);

Texture2D<float> input_scene : register(t0); // the linear depth without the first person gun, so it shades no wall behind it
Texture2D<float> input_all : register(t1); // with it

RWTexture2DArray<unorm float> output : register(u0);

[numthreads(POSTPROCESS_BLOCKSIZE, POSTPROCESS_BLOCKSIZE, 1)]
void main(uint3 DTid : SV_DispatchThreadID)
{
	const uint2 pixel = DTid.xy;
	output[uint3(pixel, 0)] = 1;

	if (directional_lights().empty())
		return;
	const ShaderEntity light = load_entity(directional_lights().first_item());
	const float3 L = light.GetDirection();
	if (L.y <= 0 || !light.IsCastingShadow())
		return;

	const float z_far = GetCamera().z_far;
	const float gone = postprocess.params1.x;
	const float z = input_scene[pixel] * z_far;
	if (z >= gone)
		return;
	if (abs(input_all[pixel] * z_far - z) > z * 0.01)
		return; // the gun in hand

	const float range = postprocess.params0.x;
	const float4x4 projection = GetCamera().projection;
	const float2 scale = float2(projection[0][0], projection[1][1]);
	const float2 shift = float2(projection[0][2], projection[1][2]);

	// too far for the whole of it to cover two pixels
	if (range * scale.y * postprocess.resolution.y * 0.5 < 2 * z)
		return;

	const float2 ndc = float2((pixel.x + 0.5) * postprocess.resolution_rcp.x * 2 - 1, 1 - (pixel.y + 0.5) * postprocess.resolution_rcp.y * 2);
	const float3 P = float3((ndc - shift) * z / scale, z);
	const float3 D = normalize(mul((float3x3)GetCamera().view, L)) * range;

	const uint steps = (uint)postprocess.params0.y;
	const float thickness = postprocess.params0.z + z * 0.002;
	const float bias = postprocess.params0.w + z * 0.002; // it grows with the distance, as the ground a pixel covers does
	const float offset = abs(dither(pixel + GetTemporalAASampleRotation()));

	for (uint i = 0; i < steps; ++i)
	{
		// closer together near the pixel, where the contact is
		float t = (i + offset + 0.25) / (steps + 0.25);
		t *= sqrt(t);
		const float3 at = P + D * t;
		if (at.z <= 0)
			break;
		const float2 screen = at.xy * scale / at.z + shift;
		const float2 uv = float2(screen.x * 0.5 + 0.5, 0.5 - screen.y * 0.5);
		if (!is_saturated(uv))
			break;
		const float behind = at.z - input_scene[uint2(uv * postprocess.resolution)] * z_far;
		if (behind > bias && behind < thickness)
		{
			// lighter toward the end of its reach and toward the distance it is gone by
			const float t2 = t * t;
			output[uint3(pixel, 0)] = max(t2 * t2, saturate((z / gone - 0.6) * 2.5));
			return;
		}
	}
}
