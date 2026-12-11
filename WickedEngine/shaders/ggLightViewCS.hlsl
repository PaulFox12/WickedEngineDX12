#include "globals.hlsli"
#include "ShaderInterop_Postprocess.h"

// GG: #293's screen views, one lighting source's own texture shown over the whole finished frame (harness LIGHT_VIEW, gg_lightview
// 10-16). params0.x: 1 its first channel as a share, drawn grey at that value (the AO, #284's sky seen), 2 its colour as light
// (SSGI's bounce, the reflections), x / (1 + x) and gamma so it stays readable, 3 its alpha as a share (#285's count, where SSR
// reflects); 0 the source is off this frame, drawn dark red

PUSHCONSTANT(postprocess, PostProcess);

Texture2D<float4> input : register(t0);

RWTexture2D<float4> output : register(u0);

[numthreads(POSTPROCESS_BLOCKSIZE, POSTPROCESS_BLOCKSIZE, 1)]
void main(uint3 DTid : SV_DispatchThreadID)
{
	if (any(DTid.xy >= postprocess.resolution))
		return;

	const float2 uv = (DTid.xy + 0.5) * postprocess.resolution_rcp;
	const float4 value = input.SampleLevel(sampler_linear_clamp, uv, 0);
	const uint show = (uint)postprocess.params0.x;

	float3 color = float3(0.25, 0, 0);
	if (show == 1)
	{
		color = saturate(value.r);
	}
	else if (show == 2)
	{
		const float3 light = max(0, value.rgb);
		color = pow(light / (1 + light), 1.0 / 2.2);
	}
	else if (show == 3)
	{
		color = saturate(value.a);
	}
	output[DTid.xy] = float4(color, 1);
}
