#ifndef WI_SHADERINTEROP_EMITTEDPARTICLE_H
#define WI_SHADERINTEROP_EMITTEDPARTICLE_H

#include "ShaderInterop.h"
#include "ShaderInterop_Renderer.h"

static const uint EMITTER_KILLBOX_COUNT = 8; // GG: boxes a particle dies in (a script's kill boxes)

struct Particle
{
	float3 position;
	float mass;
	float3 force;
	uint rotation_rotationVelocity;
	float3 velocity;
	float maxLife;
	float2 sizeBeginEnd;
	float life;
	uint color;
};

struct ParticleCounters
{
	uint aliveCount;
	uint deadCount;
	uint realEmitCount;
	uint aliveCount_afterSimulation;
	uint culledCount;
	uint cellAllocator;
};
static const uint PARTICLECOUNTER_OFFSET_ALIVECOUNT = 0;
static const uint PARTICLECOUNTER_OFFSET_DEADCOUNT = PARTICLECOUNTER_OFFSET_ALIVECOUNT + 4;
static const uint PARTICLECOUNTER_OFFSET_REALEMITCOUNT = PARTICLECOUNTER_OFFSET_DEADCOUNT + 4; // GG: the struct's realEmitCount, so the read-back statistics line up with the counters
static const uint PARTICLECOUNTER_OFFSET_ALIVECOUNT_AFTERSIMULATION = PARTICLECOUNTER_OFFSET_REALEMITCOUNT + 4;
static const uint PARTICLECOUNTER_OFFSET_CULLEDCOUNT = PARTICLECOUNTER_OFFSET_ALIVECOUNT_AFTERSIMULATION + 4;
static const uint PARTICLECOUNTER_OFFSET_CELLALLOCATOR = PARTICLECOUNTER_OFFSET_CULLEDCOUNT + 4;

static const uint EMITTER_OPTION_BIT_FRAME_BLENDING_ENABLED = 1 << 0;
static const uint EMITTER_OPTION_BIT_SPH_ENABLED = 1 << 1;
static const uint EMITTER_OPTION_BIT_MESH_SHADER_ENABLED = 1 << 2;
static const uint EMITTER_OPTION_BIT_COLLIDERS_DISABLED = 1 << 3;
static const uint EMITTER_OPTION_BIT_USE_RAIN_BLOCKER = 1 << 4;
static const uint EMITTER_OPTION_BIT_TAKE_COLOR_FROM_MESH = 1 << 5;

CBUFFER(EmittedParticleCB, CBSLOT_OTHER_EMITTEDPARTICLE)
{
	uint		xEmitBufferOffset;
	float		xEmitterRandomness;
	float		xParticleRandomColorFactor;
	float		xParticleSize;

	float		xParticleScaling;
	float		xParticleRotation;
	float		xParticleRandomFactor;
	float		xParticleNormalFactor;

	float		xParticleLifeSpan;
	float		xParticleLifeSpanRandomness;
	float		xParticleMass;
	float		xParticleMotionBlurAmount;

	uint		xEmitterMaxParticleCount;
	uint		xEmitterInstanceIndex;
	uint		xEmitterMeshGeometryOffset;
	uint		xEmitterMeshGeometryCount;

	uint2		xEmitterFramesXY;
	uint		xEmitterFrameCount;
	uint		xEmitterFrameStart;

	float2		xEmitterTexMul;
	float		xEmitterFrameRate;
	uint		xEmitterLayerMask;

	float		xSPH_h;					// smoothing radius
	float		xSPH_h_rcp;				// 1.0f / smoothing radius
	float		xSPH_h2;				// smoothing radius ^ 2
	float		xSPH_h3;				// smoothing radius ^ 3

	float		xSPH_poly6_constant;	// precomputed Poly6 kernel constant term
	float		xSPH_spiky_constant;	// precomputed Spiky kernel function constant term
	float		xSPH_visc_constant;	    // precomputed viscosity kernel function constant term
	float		xSPH_K;					// pressure constant

	float		xSPH_e;					// viscosity constant
	float		xSPH_p0;				// reference density
	uint		xEmitterOptions;
	float		xEmitterFixedTimestep;	// we can force a fixed timestep (>0) onto the simulation to avoid blowing up

	float3		xParticleGravity;
	float		xEmitterRestitution;

	float3		xParticleVelocity;
	float		xParticleDrag;

	ShaderTransform xEmitterBaseMeshUnormRemap;

	// GGMAX 2.00: GameGuru WPE emitter parameters, re-ported from the DX11 fork
	// (D:\max\WickedRepo). See GameGuru Core/PARTICLE_SYSTEM_PLAN.md section 6.
	// NOTE the DX11 fork uploaded these under CROSSED-OVER names: its
	// xParticleNormalFactorX/Y/Z carried burst_factor_*, and its
	// xParticleNormalFactor2X/Y/Z carried normal_factor_*. The names below are
	// corrected to match the emitter member they actually come from.
	float3		xParticleEndColor;			// colour-over-life target, 0-1 (DX11 endcolor_rgb / 255)
	float		xEmitterFadeinTime;			// <0 = use the stock opacity curve instead

	float3		xParticleNormalFactorXYZ;	// per-axis emission bias, phase = rand*2PI
	float		xParticleBurstFactorSpeed;

	float3		xParticleBurstFactor;		// per-axis burst bias, phase = thread index
	float		xParticleNormalRandom;

	float3		xParticleSinPos;			// sin/cos orbital spawn offset
	float		xParticleRotationRandom;

	float		xParticleSizeRandom;
	float		xParticleScalingRandom;
	float		xParticleStartRotation;
	float		xParticleRandomPos;

	float		xParticleRandomPosScale;
	uint		xTotalEmitCount;
	uint		xParticleLocalOptions;		// GG: bit 32 drawn at half resolution (its depth read at twice the pixel), 512 the spreads turned by the rotation alone
	float		xParticleFadeOutStart;		// GG: the share of a particle's life it stays fully opaque before fading (the layer's wpe_filler_1)

	// GG: the layer and script controls the DX11 branch had
	float3		xParticleWind;				// the air's velocity the drag works against (a script's layer wind)
	float		xParticleEmissiveScale;		// multiplies the material's emissive

	float3		xEmitterPrevPos;			// where the emitter was last frame, for the trail and a wrapping volume's streaks
	float		xEmitterPrevValid;

	float3		xEmitterWrapMotion;			// a wrapping volume's set motion (WParticleEffectSetWrapMotion)
	float		xEmitterWrapMotionSet;

	float3		xParticleColorTint;			// multiplies the colour
	float		xParticleOpacityScale;		// multiplies the opacity

	uint		xParticleMirror;			// bit 1 a particle may be mirrored left-right, bit 2 upside down (the layer's wpe_filler_2)
	uint		xEmitterKillBoxCount;
	float		xParticleSpreadScale;		// the layer's spread scale (the wrapping volume's box, as the emit volume)
	float		xParticleScatter;		// the sun's forward scattering on a lit GameGuru layer (0 off)

	// GG: the emitters' counters and indirect arguments are slots of pages they all share (a buffer of its own for each
	// took 64 KB for a few bytes); a sorted emitter's distances are a section of its general buffer
	uint		xEmitterCounterOffset;		// this emitter's ParticleCounters in the counter page, in bytes
	uint		xEmitterArgsOffset;			// its indirect arguments in the argument page, in bytes
	float		xParticleSkySeen;			// GG: the share of the sky seen at the emitter, times a lit layer's ambient (1 open)
	float		xParticleLampScatter;		// GG (#333): a lamp's or a sign's light passed on through a lit layer's particles (0 off)

	float4		xEmitterKillBoxMin[EMITTER_KILLBOX_COUNT];
	float4		xEmitterKillBoxMax[EMITTER_KILLBOX_COUNT];

	ShaderTransform xEmitterWorld;		// GG: the emitter's world matrix (its instance's transform is left unset, as particles are written in world space)
};

struct EmitLocation
{
	ShaderTransform transform;
	uint count;
	uint color;
	int padding0;
	int padding1;
};

static const uint THREADCOUNT_MESH_SHADER = 32;

static const uint ARGUMENTBUFFER_OFFSET_DISPATCHSIMULATION = 0;
static const uint ARGUMENTBUFFER_OFFSET_DRAWPARTICLES = wi::graphics::AlignTo(ARGUMENTBUFFER_OFFSET_DISPATCHSIMULATION + (3 * 4), IndirectDrawArgsAlignment);
static const uint ARGUMENTBUFFER_OFFSET_DRAWALIVE = ARGUMENTBUFFER_OFFSET_DRAWPARTICLES + 4 * 4; // GG (#315): every living particle, on screen or not (the smoke's shadow)

// GG: a slot of the shared counter page (a ParticleCounters) and of the shared argument page (the simulation's dispatch
// arguments, then the draw's), in bytes
static const uint PARTICLECOUNTER_STRIDE = 24;
static const uint ARGUMENTBUFFER_STRIDE = 64;

// GG: the kickoff and the finish run once for every emitter simulating this frame, a thread an emitter: their slots are
// a list of uints at slotOffset of the bound list buffer
struct EmitterBatchPush
{
	uint slotCount;
	uint slotOffset;
	uint options;	// EMITTER_OPTION_BIT_MESH_SHADER_ENABLED
	uint padding;
};
static const uint THREADCOUNT_EMITTERBATCH = 64;


// If this is not defined, SPH will be resolved as N-body simulation (O(n^2) complexity)
// If this is defined, SPH will be sorted into a hashed grid structure and response lookup will be accelerated
#define SPH_USE_ACCELERATION_GRID
static const uint SPH_PARTITION_BUCKET_COUNT = 128 * 128 * 64;

#ifdef SPH_USE_ACCELERATION_GRID
static const uint THREADCOUNT_SIMULATION = 64;
#else
static const uint THREADCOUNT_SIMULATION = 256;
#endif // SPH_USE_ACCELERATION_GRID

inline uint SPH_GridHash(int3 cellIndex)
{
	const uint p1 = 73856093;   // some large primes 
	const uint p2 = 19349663;
	const uint p3 = 83492791;
	int n = p1 * cellIndex.x ^ p2*cellIndex.y ^ p3*cellIndex.z;
	n %= SPH_PARTITION_BUCKET_COUNT;
	return n;
}
struct SPHGridCell
{
	uint count;
	uint offset;
};

// 27 neighbor offsets in a 3D grid, including center cell:
static const int3 sph_neighbor_offsets[27] = {
	int3(-1, -1, -1),
	int3(-1, -1, 0),
	int3(-1, -1, 1),
	int3(-1, 0, -1),
	int3(-1, 0, 0),
	int3(-1, 0, 1),
	int3(-1, 1, -1),
	int3(-1, 1, 0),
	int3(-1, 1, 1),
	int3(0, -1, -1),
	int3(0, -1, 0),
	int3(0, -1, 1),
	int3(0, 0, -1),
	int3(0, 0, 0),
	int3(0, 0, 1),
	int3(0, 1, -1),
	int3(0, 1, 0),
	int3(0, 1, 1),
	int3(1, -1, -1),
	int3(1, -1, 0),
	int3(1, -1, 1),
	int3(1, 0, -1),
	int3(1, 0, 0),
	int3(1, 0, 1),
	int3(1, 1, -1),
	int3(1, 1, 0),
	int3(1, 1, 1),
};

#endif // WI_SHADERINTEROP_EMITTEDPARTICLE_H

