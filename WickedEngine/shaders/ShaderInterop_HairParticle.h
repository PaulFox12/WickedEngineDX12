#ifndef WI_SHADERINTEROP_HAIRPARTICLE_H
#define WI_SHADERINTEROP_HAIRPARTICLE_H

#include "ShaderInterop.h"
#include "ShaderInterop_Renderer.h"

#define THREADCOUNT_SIMULATEHAIR 64

struct alignas(16) PatchSimulationData
{
	float3 prevTail;
	float padding0;
	float3 currentTail;
	float padding1;
};

enum HAIR_FLAGS
{
	HAIR_FLAG_REGENERATE_FRAME = 1 << 0,
	HAIR_FLAG_UNORM_POS = 1 << 1,
	HAIR_FLAG_CAMERA_BEND = 1 << 2,
	// GGMAX 1.87 (flicker hunt): freeze merged grass's per-strand type resolution. Strands keep
	// the entity's own type instead of adopting the paint cell's, so every per-type parameter
	// becomes uniform across the system. If the scene-wide per-frame churn dies with this set,
	// the flicker IS the type resolution; if it survives, type resolution is exonerated.
	// Diagnostic only — it changes what renders, so judge it on CONSECUTIVE-FRAME diff within
	// one config, never against a different config's image.
	HAIR_FLAG_GG_FREEZE_TYPE = 1 << 3,
	// GGMAX 1.88: SELECTIVE freezes — same idea, one parameter at a time, so the surviving
	// suspects can be separated. Whole-freeze proved the flicker is in the type-dependent path
	// (11.9 -> 0.2 meanAbsDiff); these say WHICH parameter.
	HAIR_FLAG_GG_FREEZE_PRESENT = 1 << 4,   // ignore per-type `present` (never kill a strand by it)
	HAIR_FLAG_GG_FREEZE_TEXTURE = 1 << 5,   // every strand uses type 0's blade texture
	HAIR_FLAG_GG_FREEZE_LENGTH  = 1 << 6,   // every strand uses type 0's length
	// GGMAX 1.90: debug visualisation - hair PS returns the raw per-strand grasstype as a flat
	// colour. Never touches a descriptor, so it separates "type value is wrong" from "texture
	// fetch is wrong". SET_GRASSTYPEFREEZE 5.
	HAIR_FLAG_GG_DEBUG_TYPEVIS = 1 << 7,
	// GGMAX 1.93: write a STABLE per-strand hash into the type channel instead of the resolved
	// type. Combined with TYPEVIS this is the discriminator: if the visualisation goes stable the
	// vertex write/read plumbing is sound and gg_resolved_type is the churning input; if it still
	// churns the plumbing itself is corrupt. Mask bit 32.
	HAIR_FLAG_GG_DEBUG_STABLETYPE = 1 << 8,
	// GGMAX 1.94: suppress the cull early-return so EVERY strand writes its vertex slots every
	// frame. If the churn collapses with this set, the unwritten-slot path at the early return
	// is the corruption. Mask bit 64.
	HAIR_FLAG_GG_DEBUG_ALWAYSWRITE = 1 << 9,
	// GGMAX 1.95: resolve xHairGrassTypes[].textureIndex via a UNIFORM-index compare loop in the
	// hair PS instead of a divergent dynamic CB-array read. The 2026-08-04 ladder proved the
	// flicker is the texture fetch alone (mode 4 collapses 12.0 -> 0.3 while width/length/etc
	// still vary), the fetched INDEX VALUE is stable (mode 48), and streaming is exonerated
	// (paused-from-second-zero churn unchanged). The one unhardened step left is the CB read at
	// hairparticleHF.hlsli GGGetGrassTexture: 1.89 wrapped the DESCRIPTOR index in
	// NonUniformResourceIndex but the CB-array read one line earlier can be scalarized
	// (readfirstlane) by the compiler, handing every pixel-wave the first active lane's texture
	// — square wave-tile patches, re-rolled per frame by rasterizer wave packing. It also
	// explains why 1.89's predicted waterfall never appeared: idx was already wave-uniform.
	// Mask bit 128. If churn collapses with this set, the CB read is the flicker.
	// RESULT 2026-08-04: churn UNCHANGED (12.26/12.29/12.36 vs control 12.5) — the CB read is
	// NOT scalarized. Kept for the ledger. Together with FREEZE_TEXTURE collapsing to 0.30 this
	// narrows the defect to the per-type textures themselves being sampled: either one type's
	// descriptor points at per-frame-changing content, or divergent-resource sampling per se.
	HAIR_FLAG_GG_DEBUG_UNIFORMCB = 1 << 10,
	// GGMAX 3.117: DX11 grass FAR-FIELD falloff (GG grass only). Replaces the 1.49b strand LOD AND the
	// 80%..100% view-distance fade: every strand is drawn at full size out to xHairGGLodStep2Dist (= the
	// Grass Draw Distance L), then drops at its OWN threshold L + u*(R-L), R = xHairGGLodStep4Dist, u =
	// mean of three hashed uniforms - DX11 GGGrassPS discarded a pixel when dist > noise*2500 + L with a
	// bilinear-filtered noise (effective sd ~0.17, 50% at L+1250); Irwin-Hall n=3 has sd 0.167. No widening.
	HAIR_FLAG_GG_DX11_FALLOFF = 1 << 11,
	// GG: strands of no length drawn too, as empty quads, as stock Wicked does; without it they are left out of the draw.
	// For measuring only: harness SET_GRASSEMPTY 1
	HAIR_FLAG_GG_DRAW_EMPTY = 1 << 12,
	// GG: a strand hidden by a kill box (not a kill circle) is still simulated, not drawn, so a collider keeps it pressed
	// while it is hidden. Harness SET_GRASSHIDDENSIM 0|1
	HAIR_FLAG_GG_HIDDEN_SIM = 1 << 13,
	// GGMAX 1.95b: bits 16-23 of xHairFlags carry (forcedType+1); non-zero forces EVERY pixel's
	// texture lookup to that type — a "FREEZE_TEXTURE for each k". The bisector for the two
	// worlds above: if some forced type k churns while the others are clean, type k's texture
	// content is the flicker (name the resource via DUMP_GRASSTYPES); if every forced type is
	// clean individually but the real mixed scene churns, divergent sampling itself is the bug.
	// Harness: SET_GRASSTYPEFREEZE (k+1)*256.
};
#define HAIR_FLAG_GG_FORCETYPE_SHIFT 16u
#define HAIR_FLAG_GG_FORCETYPE_MASK 0xFFu

struct HairParticleAtlasRect
{
	float4 texMulAdd;
	float size;
	float aspect;
	float padding1;
	float padding2;
};

// GGMAX 1.74 merged grass: one hair system per terrain CHUNK instead of one per
// (chunk x painted type). Measured on the TESTPRO1 benchmark the chunks carry 7-8 painted
// types each, so the per-type split was allocating ~10x the strand buffers actually needed
// and running ~10x the strand physics, with all but one type per cell emitting degenerate
// zero-area quads. In merged mode the simulate CS resolves each strand's type from the paint
// map and indexes this table instead of killing the strand, so one system draws what N did.
//
// Placement is bit-identical, not merely equivalent: every per-type system in a chunk already
// shared the same randomSeed, emitter mesh and index list, and strandCount is per CHUNK. So
// strand i sits on the same triangle with the same barycentrics in every type's system, a
// paint cell holds exactly one type, and the surviving sets are disjoint with union exactly
// "strands on painted cells".
// GG kill shape, two float4: centre.xyz and the cos of its yaw, then half.xyz along its own axes and the sin of its
// yaw; half.x below 0 is a circle of radius -half.x and half height half.y, which kills within half.z when that is over 0
// and flattens the grass between half.z and its radius (a blast's ring, SetProjectedDecalGrass's bend). A local point is
// (d.x c - d.z s, d.y, d.x s + d.z c) for d = p - centre, the turn GameGuru's flat areas and an object's angle Y use
#define GG_HAIR_SHAPE_FLOAT4S 2

// GG: the most tiles of finer ground a side (xHairGGGround)
#define GG_HAIR_GROUND_SIDE 6

#define GG_HAIR_MAX_GRASS_TYPES 88
#define GG_HAIR_GRASS_MERGED 0xFFFFFFFFu   // xHairGrassType sentinel meaning "this system owns every type"

struct GGHairGrassType
{
	float length;
	float width;
	float stiffness;
	float drag;

	float viewDistance;
	uint textureIndex;      // bindless SRV descriptor index of this type's blade DDS
	uint billboardCount;    // 1 for weed/kelp/seaweed, 2 for the rest
	// 1 = this type is painted in this chunk, 0 = absent. Absent types must NOT render: the
	// per-type build only ever created a system for types the chunk scan reported, so a cell
	// naming an unscanned type drew nothing. Merged mode would happily draw it and read denser
	// than the reference — measured +1.45 pp coverage on the flower benchmark before this gate.
	float present;
};

CBUFFER(HairParticleCB, CBSLOT_OTHER_HAIRPARTICLE)
{
	ShaderTransform xHairTransform;
	ShaderTransform xHairBaseMeshUnormRemap;

	uint xHairFlags;
	float xHairLength;
	float xHairStiffness;
	float xHairDrag;

	uint xHairParticleCount;
	uint xHairStrandCount;
	uint xHairSegmentCount;
	uint xHairRandomSeed;

	float xHairViewDistance;
	uint xHairBaseMeshIndexCount;
	uint xHairInstanceIndex;
	uint xHairLayerMask;

	float xHairRandomness;
	float xHairAspect;
	float xHairUniformity;
	uint xHairAtlasRectCount;

	float xHairGravityPower;
	uint xHairBillboardCount;
	// GGMAX 3.117: under HAIR_FLAG_GG_DX11_FALLOFF these three fields mean something else - Step2Dist = L
	// (full size to here; 0 is a valid L = dissolve from the camera), Step4Dist = R (gone by here),
	// WidthBoost = 1 (unused) - and the flag test comes first, so the 1.49b shape below never runs.
	// GGMAX 1.49b grass strand LOD (Step2Dist 0 = disabled -> stock behavior). Around
	// Step2Dist half the strands drop, around Step4Dist half the remainder — each strand at
	// its own hash-jittered radius (+-15%) so camera motion causes sparse single-blade events,
	// never a synchronized ring (the 1.49 two-shade shimmer). Survivors widen by an exact
	// hyperbolic 1/survivorFraction ramp aligned to the drop window; at WidthBoost=2.0 the
	// expected screen coverage is conserved through both bands. Deterministic per strand
	// (hashed strand id + camera distance only): bit-stable at a parked camera (1.37 lesson).
	float xHairGGLodStep2Dist;
	float xHairGGLodStep4Dist;

	// GG-MAX Stage 3 Option B: per-strand visibility from a world-space paint mask.
	// xHairGrassType > 0 turns it on; the simulate CS samples a Texture2D<float> bound
	// at t4 in the simulate dispatch (R8_UNORM byte / 255) at uv = (worldXZ - origin) *
	// invWorldSize + 0.5 and zeros strand_length when the cell type doesn't match.
	// 0 = disabled — pure Wicked behavior, no shader sampling, no GG plumbing required.
	uint xHairGrassType;
	float xHairGrassMapInvWorldSize;
	float xHairGrassMapOriginX;
	float xHairGrassMapOriginZ;

	// GG-MAX Stage B.10: per-strand altitude filter — applied only when xHairGrassType != 0.
	// Strand world Y (base.y) is compared to xHairGrassWaterHeight; strands above use the
	// above-water pair [min, max], strands below use the underwater pair. Both cutoffs are
	// inclusive. Set min < world floor and max > world ceiling to disable that half — the
	// GG-side defaults (min = -1000, max = 30000; min_uw = -7000, max_uw = 1000) act as
	// "no filter" so out-of-the-box levels see zero behavioral change.
	float xHairGrassWaterHeight;
	float xHairGrassMinHeight;
	float xHairGrassMaxHeight;
	float xHairGrassMinHeightUnderwater;
	float xHairGrassMaxHeightUnderwater;
	float xHairGGLodWidthBoost; // GGMAX 1.49b widening endpoint per halving; 2.0 = coverage-neutral, <2 = far thinning
	// GGMAX 1.95: number of live entries in xHairGrassTypes[] (0 outside merged mode), so the
	// uniform-index resolve loop is bounded by the ~7-8 painted types instead of all 88 slots.
	uint xHairGrassTypeCount;
	// GG kill shapes: no strand rooted inside one is drawn. This system's shapes start at xHairGGShapeOffset in
	// hairGGShapes (simulate CS t5), GG_HAIR_SHAPE_FLOAT4S float4 each (above): its xHairGGKillCount kill shapes (the game's
	// boxes under vehicles, the circles under blast decals), then its xHairGGAreaCount flat areas, the pads and Clear
	// Grass and Trees areas crossing its chunk. The areas are read only for a strand in a grass-map cell they cleared
	// but only partly cover (its bit in the edge map, t6), which keeps its grass outside every area, so the grass
	// grows to an area's edge and never inside it
	uint xHairGGShapeOffset;

	uint xHairGGKillCount;
	uint xHairGGAreaCount;
	float xHairGGShadeRoot; // GG (SetGrassShade): the blade's light at its root and at its tip, multipliers (1 as lit)
	float xHairGGShadeTip;
	// GG: the blade's sky light (ambient), its back-lit glow (subsurface) and its direct light (sun, moon, lights),
	// multipliers (1 as lit). DX11 drew the grass at 0.45 of its light, sun and sky alike; the blades' own normals here
	// dim the sun less than that and the sky not at all, so the grass was brighter, twice as bright by night
	float xHairGGAmbient;
	float xHairGGSubsurface;
	float xHairGGDirect;
	uint xHairGGGroundSide; // the finer ground (below): its tiles a side, 0 none

	// GG: finer ground lying on the emitter (GameGuru's fine sculpted ground, #294): a square of tiles a side, each a mesh of its
	// own with a grid of vertices, or none. A strand on one stands on it, not on the emitter under it. The corner's x and z in
	// the emitter's space, a tile's width, its cells a side; then a tile's vertex positions (a descriptor, ~0 no tile), x first
	float4 xHairGGGroundAt;
	uint4 xHairGGGround[(GG_HAIR_GROUND_SIDE * GG_HAIR_GROUND_SIDE + 3) / 4];

	HairParticleAtlasRect xHairAtlasRects[64];

	// GGMAX 1.74: per-type parameters, indexed by the strand's resolved grass type. Only read
	// when xHairGrassType == GG_HAIR_GRASS_MERGED; costs 2816 B of a 64 KB budget.
	GGHairGrassType xHairGrassTypes[GG_HAIR_MAX_GRASS_TYPES];
};

#endif // WI_SHADERINTEROP_HAIRPARTICLE_H
