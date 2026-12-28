#include "ggSmokeShadow.hlsli"

// GG (#315): the light a sprite lets through, multiplied into the map, and how near the sun it is, the nearest kept
float4 main(GGSmokeVertex input) : SV_TARGET
{
	ShaderMaterial material = EmitterGetMaterial();
	float alpha = 1;
	[branch]
	if (material.textures[BASECOLORMAP].IsValid())
	{
		alpha = material.textures[BASECOLORMAP].Sample(sampler_linear_clamp, input.tex.xyxy).a;
		[branch]
		if (xEmitterOptions & EMITTER_OPTION_BIT_FRAME_BLENDING_ENABLED)
			alpha = lerp(alpha, material.textures[BASECOLORMAP].Sample(sampler_linear_clamp, input.tex.zwzw).a, input.frameBlend);
	}
	const float held = saturate(alpha * input.opacity);
	clip(held - 0.02);
	return float4((1 - held).xxx, input.toward);
}
