#ifdef EMITTEDPARTICLE_LIGHTING
#define TRANSPARENT // the transparent pass's light lists, as the lit pixel shader
#define DISABLE_DECALS
#define DISABLE_VOXELGI
#endif // EMITTEDPARTICLE_LIGHTING
#include "globals.hlsli"
#include "ggEmitterRS.hlsli"
#include "ShaderInterop_EmittedParticle.h"
#include "emittedparticleHF.hlsli"
#include "fogHF.hlsli"
#include "ggFroxelSampleHF.hlsli"
#ifdef EMITTEDPARTICLE_LIGHTING
#include "shadingHF.hlsli"

// GG: a GameGuru layer (legacy .PE) is lit here, at each corner and at the sprite's centre, rather than by every pixel it
// covers, as the DX11 build lit it: the light across a sprite is smooth, so the puffs of a cloud blend into each other
// instead of each reading as a lit ball with a dark rim. The light at a point of the sprite facing N: the lights of the
// screen tile the point falls in (the nearest at the screen's edge for one off it), their shadows, the ambient and the
// environment; the direct light divided by PI as objects have it (the BRDF's diffuse term leaves it out)
float3 ParticleLight(float3 P, float3 N)
{
	ShaderMaterial material = EmitterGetMaterial();
	Lighting lighting;
	lighting.create(0, 0, GetAmbient(N) * xParticleSkySeen, 0); // GG: the sky seen at the emitter (#284)

	Surface surface;
	surface.init();
	surface.create(material, half4(1, 1, 1, 1), surfacemap_simple);
	surface.P = P;
	surface.N = N;
	surface.V = normalize(GetCamera().position - P);
	const float4 clip = mul(GetCamera().view_projection, float4(P, 1));
	const float2 ndc = clip.xy / max(clip.w, 0.0001);
	const float2 res = float2(GetCamera().internal_resolution);
	surface.pixel = (min16uint2)clamp((ndc * float2(0.5, -0.5) + 0.5) * res, 0, res - 1);
	surface.sss = material.GetSSS();
	surface.sss_inv = material.GetSSSInverse();
	surface.update();
	// no Fresnel on a particle's light: smoke and dust are clouds of grains, not a surface with an interface, and the
	// Fresnel factor took the diffuse light away when the light was behind the cloud, where real smoke brightens; with no
	// reflectance F_Schlick is 0, so the diffuse is the full light, as the DX11 build lit it
	surface.f0 = 0;

	TiledLighting(surface, lighting, GetFlatTileIndex(surface.pixel));
	float3 light = lighting.direct.diffuse / PI + lighting.indirect.diffuse;

	// the sun's forward scattering, by the strength set (SetParticleScatter; 0, the default, skips it): a cloud with the sun
	// behind it glows, brightest looking toward the sun through it (ComputeScattering, Henyey-Greenstein). The sun's light
	// is taken through light_directional with the surface turned to face it, so its cascaded shadow applies and a cloud in
	// shadow stays dark; the light code returns early for a surface facing away, which a backlit sprite's own normal does
	[branch]
	if (xParticleScatter > 0 && !directional_lights().empty())
	{
		ShaderEntityIterator iterator = directional_lights();
		for (uint entity_index = iterator.first_item(); entity_index < iterator.end_item(); ++entity_index)
		{
			ShaderEntity sun = load_entity(entity_index);
			if (sun.IsStaticLight())
				continue;
			const float3 L = sun.GetDirection();
			Surface facing = surface;
			facing.N = L;
			facing.V = L; // the view along the light too: no Fresnel, and the half vector never degenerate (NaN looking straight at the sun)
			Lighting sunlight;
			sunlight.create(0, 0, 0, 0);
			light_directional(sun, facing, sunlight);
			light += xParticleScatter * ComputeScattering(saturate(dot(L, -surface.V))) * sunlight.direct.diffuse;
		}
	}
	return light;
}

// GG (#333): the lamps', headlamps' and signs' light passed on through a drop of rain toward the eye, brightest looking toward the lamp
// through it, as the sun's above: a drop's own face is turned to the eye, so a lamp behind it lit only its edges and rain under a
// streetlamp stayed dark. Each light is taken with the surface turned to face it, so its range, its cone and its shadow all count
float3 ParticleLampScatter(float3 P)
{
	ShaderMaterial material = EmitterGetMaterial();
	Surface surface;
	surface.init();
	surface.create(material, half4(1, 1, 1, 1), surfacemap_simple);
	surface.P = P;
	surface.f0 = 0;
	const float3 look = normalize(P - GetCamera().position);
	const float4 clip = mul(GetCamera().view_projection, float4(P, 1));
	const float2 ndc = clip.xy / max(clip.w, 0.0001);
	const float2 res = float2(GetCamera().internal_resolution);
	surface.pixel = (min16uint2)clamp((ndc * float2(0.5, -0.5) + 0.5) * res, 0, res - 1);
	const uint tile = GetFlatTileIndex(surface.pixel);
	float3 light = 0;
	ShaderEntityIterator iterator = lights();
	for (uint bucket = iterator.first_bucket(); bucket <= iterator.last_bucket(); ++bucket)
	{
		uint bits = iterator.mask_entity(bucket, load_entitytile(tile + bucket));
		[loop]
		while (bits != 0)
		{
			const uint bit_index = firstbitlow(bits);
			bits ^= 1u << bit_index;
			ShaderEntity lamp = load_entity(bucket * 32 + bit_index);
			const uint type = lamp.GetType();
			if (type == ENTITY_TYPE_DIRECTIONALLIGHT || lamp.IsStaticLight())
				continue;
			const float3 L = normalize(lamp.position - P);
			const float phase = ComputeScattering(saturate(dot(L, look)));
			if (phase < 0.03) // off to the side or behind the eye
				continue;
			surface.N = L;
			surface.V = L; // no Fresnel, and the half vector is never none
			surface.update();
			Lighting lit;
			lit.create(0, 0, 0, 0);
			[branch]
			switch (type)
			{
			case ENTITY_TYPE_SPOTLIGHT: light_spot(lamp, surface, lit); break;
			case ENTITY_TYPE_POINTLIGHT: light_point(lamp, surface, lit); break;
			case ENTITY_TYPE_RECTLIGHT: light_rect(lamp, surface, lit); break;
			}
			light += phase * lit.direct.diffuse;
		}
	}
	return light;
}

// the sprite's rounded normal at a place on it (0-1 across, unrotated), as the pixel shader makes it
float3 ParticleNormal(float2 unrotated_uv)
{
	float3 N;
	N.x = -cos(PI * unrotated_uv.x);
	N.y = cos(PI * unrotated_uv.y);
	N.z = -sin(PI * length(unrotated_uv));
	return normalize(mul((float3x3)GetCamera().inverse_view, N));
}
#endif // EMITTEDPARTICLE_LIGHTING

static const float3 BILLBOARD[] = {
	float3(-1, -1, 0),	// 0
	float3(1, -1, 0),	// 1
	float3(-1, 1, 0),	// 2
	float3(1, 1, 0),	// 4
};

StructuredBuffer<Particle> particleBuffer : register(t1);
StructuredBuffer<uint> culledIndirectionBuffer : register(t2);
StructuredBuffer<uint> culledIndirectionBuffer2 : register(t3);

VertextoPixel main(uint vid : SV_VertexID, uint instanceID : SV_InstanceID)
{
	ShaderGeometry geometry = EmitterGetGeometry();

	uint particleIndex = culledIndirectionBuffer2[culledIndirectionBuffer[instanceID]];
	uint vertexID = particleIndex * 4 + vid;

	float3 position = bindless_buffers_float4[descriptor_index(geometry.vb_pos_wind)][vertexID].xyz;
	float3 normal = normalize(bindless_buffers_float4[descriptor_index(geometry.vb_nor)][vertexID].xyz);
	float4 uvsets = bindless_buffers_float4[descriptor_index(geometry.vb_uvs)][vertexID];
	float4 color = bindless_buffers_float4[descriptor_index(geometry.vb_col)][vertexID];

	// load particle data:
	Particle particle = particleBuffer[particleIndex];

	// calculate render properties from life:
	float lifeLerp = 1 - particle.life / particle.maxLife;
	float size = lerp(particle.sizeBeginEnd.x, particle.sizeBeginEnd.y, lifeLerp);

	// Sprite sheet UV transform:
	const float spriteframe = xEmitterFrameRate == 0 ? 
		lerp(xEmitterFrameStart, xEmitterFrameCount, lifeLerp) : 
		((xEmitterFrameStart + (particle.maxLife - particle.life) * xEmitterFrameRate) % xEmitterFrameCount);
	const float frameBlend = frac(spriteframe);

	VertextoPixel Out;
	Out.pos = float4(position, 1);
	Out.clip = dot(Out.pos, GetCamera().clip_plane);
	Out.pos = mul(GetCamera().view_projection, Out.pos);
	Out.tex = uvsets;
	Out.size = half(size);
	Out.color = pack_rgba(color);
	Out.unrotated_uv = half2(BILLBOARD[vertexID % 4].xy * float2(1, -1) * 0.5f + 0.5f);
	Out.frameBlend = half(frameBlend);
#ifdef EMITTEDPARTICLE_LIGHTING
	Out.litCorner = 0;
	Out.litCentre = 0;
	[branch]
	if (xEmitterFadeinTime >= 0) // GG: a GameGuru layer (the legacy .PE discriminator)
	{
		Out.litCorner = ParticleLight(position, ParticleNormal(float2(Out.unrotated_uv)));
		Out.litCentre = ParticleLight(particle.position, ParticleNormal(float2(0.5, 0.5)));
		[branch]
		if (xParticleLampScatter > 0)
		{
			const float3 through = xParticleLampScatter * ParticleLampScatter(particle.position); // GG (#333): the same over the whole drop
			Out.litCorner += through;
			Out.litCentre += through;
		}
	}
#endif // EMITTEDPARTICLE_LIGHTING
	// GG: the scene's fog here for the pixel shader, none for a layer that skips it (option bit 4)
	Out.fog = 0;
	Out.froxel = half4(0, 0, 0, 1);
	[branch]
	if ((xParticleLocalOptions & 4) == 0)
	{
		Out.froxel = GGFroxelAt(position);
		float3 fogV = GetCamera().position - position;
		const float fogDist = length(fogV);
		fogV /= max(fogDist, 0.0001);
		Out.fog = GetFog(fogDist, GetCamera().position, -fogV);
	}
	return Out;
}
