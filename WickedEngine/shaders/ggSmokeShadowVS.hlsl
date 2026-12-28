#include "ggSmokeShadow.hlsli"

// GG (#315): every living particle of an emitter as a sprite facing the sun, in the smoke's shadow map (ggSmokeShadowHF.hlsli). Its turn,
// stretch, sheet frame and opacity are those of the sprite the simulation wrote for the camera
StructuredBuffer<Particle> particleBuffer : register(t1);
StructuredBuffer<uint> aliveBuffer : register(t2);

GGSmokeVertex main(uint vid : SV_VertexID, uint instanceID : SV_InstanceID)
{
	ShaderGeometry geometry = EmitterGetGeometry();
	const uint particleIndex = aliveBuffer[instanceID];
	const uint vertexID = particleIndex * 4 + vid;
	Particle particle = particleBuffer[particleIndex];

	const float3 corner = bindless_buffers_float4[descriptor_index(geometry.vb_pos_wind)][vertexID].xyz;
	const float2 quad = mul((float3x3)GetCamera().view, corner - particle.position).xy;

	const float lifeLerp = 1 - particle.life / particle.maxLife;
	const float spriteframe = xEmitterFrameRate == 0 ?
		lerp(xEmitterFrameStart, xEmitterFrameCount, lifeLerp) :
		((xEmitterFrameStart + (particle.maxLife - particle.life) * xEmitterFrameRate) % xEmitterFrameCount);

	const float4 x = GetFrame().gg_smoke_x, y = GetFrame().gg_smoke_y, z = GetFrame().gg_smoke_z;
	GGSmokeVertex Out;
	Out.toward = saturate(dot(particle.position, z.xyz) + z.w);
	Out.pos = float4(dot(particle.position, x.xyz) + x.w + quad.x * length(x.xyz), dot(particle.position, y.xyz) + y.w + quad.y * length(y.xyz), 0.5, 1);
	Out.tex = bindless_buffers_float4[descriptor_index(geometry.vb_uvs)][vertexID];
	Out.frameBlend = frac(spriteframe);
	Out.opacity = bindless_buffers_float4[descriptor_index(geometry.vb_col)][vertexID].a;
	return Out;
}
