#ifndef WI_SHADER_GG_SMOKESHADOW
#define WI_SHADER_GG_SMOKESHADOW
#include "globals.hlsli"
#include "ggEmitterRS.hlsli"
#include "ShaderInterop_EmittedParticle.h"
#include "emittedparticleHF.hlsli"

struct GGSmokeVertex
{
	float4 pos : SV_POSITION;
	float4 tex : TEXCOORD0;
	nointerpolation float frameBlend : FRAMEBLEND;
	nointerpolation float opacity : OPACITY;
	nointerpolation float toward : TOWARD;
};

#endif // WI_SHADER_GG_SMOKESHADOW
