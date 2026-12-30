#ifndef WI_OBJECTSHADER_HF
#define WI_OBJECTSHADER_HF

#ifdef TRANSPARENT
#define TRANSPARENT_SHADOWMAP_SECONDARY_DEPTH_CHECK
#else
#define SHADOW_MASK_ENABLED
#endif // TRANSPARENT

#if !defined(TRANSPARENT) && !defined(PREPASS) && !defined(ENVMAPRENDERING)
#define DISABLE_ALPHATEST
#endif // !defined(TRANSPARENT) && !defined(PREPASS) && !defined(ENVMAPRENDERING)

// ★★★ GGMAX 3.34: SUPER QUICK OBJECTS - a three-rung ladder of opaque pixel shaders.
//
// The 3.31 version of Super Quick only collapsed exotic material permutations onto base PBR, and
// on a scene whose materials are all already PBR that is a no-op - which is exactly what Lee
// measured on the AMD card: the tickbox did nothing. This is the real thing.
//
// The rungs are chosen so that the STEPS BETWEEN THEM are the measurement. Each one removes a
// different suspect, so the delta between two rungs attributes the cost to a named cause:
//
//   GG_SQ_FLAT     no texture fetch of any kind. Base colour comes from the vertex/material
//                  colour (already an interpolant), lit by one cube-mip ambient lookup and one
//                  N.L against the sun constant. This is the FLOOR - what it costs to put these
//                  polygons on screen at all. Whatever Opaque Scene still costs here is NOT
//                  pixel shading, and no shader edit will ever reach it.
//   GG_SQ_AMBIENT  + the albedo texture. FLAT -> AMBIENT is therefore the price of texture
//                  bandwidth and filtering, isolated from everything else.
//   GG_SQ_LIT      + tiled lighting and shadow sampling. AMBIENT -> LIT is the price of the
//                  lights. Still no normal map, no ORM, no emissive/specular/occlusion maps, no
//                  decals, no SSAO/SSR/SSGI, no lightmap, no rim, no saturation matrix - so
//                  LIT -> off is the price of all the remaining per-pixel material work.
//
// ★ Only the OPAQUE MAIN pass is touched, and only the PIXEL shader. The vertex shader is left
// bit-identical to stock on purpose: RENDERPASS_MAIN runs depth-test EQUAL against the Z-prepass
// (DSSTYPE_DEPTHREADEQUAL, ComparisonFunc::EQUAL), so the two passes' vertex maths is a
// correctness contract - a differently-scheduled position moves the vertex in world space and the
// colour fragment then fails the equality test, leaving an unwritten gbuffer that reads BLACK.
// That failure has already been paid for once in this port. Do not "optimise" the VS here.
//
// ⚠ Note DISABLE_ALPHATEST is already in force above for this pass: the prepass did the alpha
// cutout and EQUAL depth means MAIN can only shade pixels the prepass kept. So the opaque main
// shader has no cutout to preserve and needs no albedo fetch for one - which is what makes a
// genuinely zero-texture rung possible at all.
#if defined(GG_SQ_FLAT) || defined(GG_SQ_AMBIENT) || defined(GG_SQ_LIT)
#define GG_SUPERQUICK
#endif

#ifdef PLANARREFLECTION
#define DISABLE_ENVMAPS
#define DISABLE_VOXELGI
#endif // PLANARREFLECTION

#ifdef WATER
#define DISABLE_ENVMAPS
#define DISABLE_VOXELGI
#endif // WATER

//#define LIGHTMAP_QUALITY_BICUBIC

#ifdef DISABLE_ALPHATEST
#define EARLY_DEPTH_STENCIL
#endif // DISABLE_ALPHATEST

#ifdef EARLY_DEPTH_STENCIL
#define SVT_FEEDBACK
#endif // EARLY_DEPTH_STENCIL

#ifdef TERRAINBLENDED
#define TEXTURE_SLOT_NONUNIFORM
#endif // TERRAINBLENDED

// ⚠ GGMAX 3.35c: the Super Quick layout must NOT disable sparse virtual texturing.
//
// DISABLE_SVT is not cosmetic - ShaderInterop_Renderer.h uses it to choose between SampleVirtual
// (which resolves through the residency map) and a plain tex.Sample. For a genuinely sparse
// material the plain sample reads the physical TILE ATLAS with virtual UVs, which is not a blurrier
// picture, it is the wrong texels. The Super Quick rungs sample albedo, so they need the real path.
//
// GGMAX 3.127: nor may the env probe capture (envMapPS). With DISABLE_SVT every near-ring terrain chunk in a
// probe sampled its whole 16384x12288 tile atlas squashed over the chunk (texMulAdd 1,1,0,0) - a mosaic of
// foreign tiles in every probe, the corrupt patches on reflective objects. ENVMAPRENDERING never gets
// SVT_FEEDBACK (no early depth), so the probe reads whatever is resident, at the coarsest resident mip where
// the main view has not asked for more - DX11's probe shader walked the page table the same way. Pixel
// shader only: envMapVS / vxgi_temporalCS also define ENVMAPRENDERING and SampleVirtual uses derivatives.
#if !defined(OBJECTSHADER_LAYOUT_COMMON) && !defined(OBJECTSHADER_LAYOUT_GG_SUPERQUICK) && !(defined(ENVMAPRENDERING) && defined(OBJECTSHADER_COMPILE_PS))
#define DISABLE_SVT
#endif // !OBJECTSHADER_LAYOUT_COMMON && !OBJECTSHADER_LAYOUT_GG_SUPERQUICK && !(ENVMAPRENDERING PS)

#include "globals.hlsli"
#include "brdf.hlsli"
#include "lightingHF.hlsli"
#include "skyAtmosphere.hlsli"
#ifdef TRANSPARENT
#include "ggFroxelSampleHF.hlsli"
#endif // TRANSPARENT
#include "fogHF.hlsli"
#include "ShaderInterop_SurfelGI.h"
#include "ShaderInterop_DDGI.h"
#include "shadingHF.hlsli"
#include "ggTerrainRockHF.hlsli" // GGMAX: Steep Rock on the terrain's chunks
#include "ggTerrainWetHF.hlsli" // GGMAX: the wet ground's response (SetTerrainWetness)
#include "ggTracksHF.hlsli" // GG (#320)
#include "ggPaveWearHF.hlsli" // GG: worn paving (#306)
#include "ggTerrainReliefHF.hlsli" // GG: the ground with depth close by (#237)
#include "ggRoomsHF.hlsli" // GG: rooms behind the windows (#310)

// DEFINITIONS
//////////////////

PUSHCONSTANT(push, ObjectPushConstants);

#define GetMesh() (load_geometry(push.geometryIndex))
#define GetMaterial() (load_material(push.materialIndex))

//#define sampler_objectshader bindless_samplers[descriptor_index(GetMaterial().sampler_descriptor)]
#define sampler_objectshader bindless_samplers[descriptor_index(push.wrapSamplerIndex)] // This one loads it faster from push constant than the above that loads from material struct but it must be fed per draw call
#define sampler_objectshader_clamp bindless_samplers[descriptor_index(push.clampSamplerIndex)]

// Use these to compile this file as shader prototype:
//#define OBJECTSHADER_COMPILE_VS				- compile vertex shader prototype
//#define OBJECTSHADER_COMPILE_PS				- compile pixel shader prototype

// Use these to define the expected layout for the shader:
//#define OBJECTSHADER_LAYOUT_SHADOW			- layout for shadow pass
//#define OBJECTSHADER_LAYOUT_SHADOW_TEX		- layout for shadow pass and alpha test or transparency
//#define OBJECTSHADER_LAYOUT_PREPASS			- layout for prepass
//#define OBJECTSHADER_LAYOUT_PREPASS_TEX		- layout for prepass and alpha test or dithering
//#define OBJECTSHADER_LAYOUT_COMMON			- layout for common passes

// Use these to enable features for the shader:
//	(Some of these are enabled automatically with OBJECTSHADER_LAYOUT defines)
//#define OBJECTSHADER_USE_CLIPPLANE				- shader will be clipped according to camera clip planes
//#define OBJECTSHADER_USE_COLOR					- shader will use colors (material color, vertex color...)
//#define OBJECTSHADER_USE_DITHERING				- shader will use dithered transparency
//#define OBJECTSHADER_USE_UVSETS					- shader will sample textures with uv sets
//#define OBJECTSHADER_USE_NORMAL					- shader will use normals
//#define OBJECTSHADER_USE_TANGENT					- shader will use tangents, normal mapping
//#define OBJECTSHADER_USE_EMISSIVE					- shader will use emissive
//#define OBJECTSHADER_USE_RENDERTARGETARRAYINDEX	- shader will use dynamic render target slice selection
//#define OBJECTSHADER_USE_VIEWPORTARRAYINDEX		- shader will use dynamic viewport selection
//#define OBJECTSHADER_USE_NOCAMERA					- shader will not use camera space transform
//#define OBJECTSHADER_USE_INSTANCEINDEX			- shader will use instance ID
//#define OBJECTSHADER_USE_CAMERAINDEX				- shader will use camera ID
//#define OBJECTSHADER_USE_COMMON					- shader will use atlas, ambient occlusion, wetmap
//#define OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER	- shader will load vertex ID through provoking index buffer reordering


#ifdef OBJECTSHADER_LAYOUT_SHADOW
#define OBJECTSHADER_USE_CAMERAINDEX
#endif // OBJECTSHADER_LAYOUT_SHADOW

#ifdef OBJECTSHADER_LAYOUT_SHADOW_TEX
#define OBJECTSHADER_USE_INSTANCEINDEX
#define OBJECTSHADER_USE_UVSETS
#define OBJECTSHADER_USE_CAMERAINDEX
#endif // OBJECTSHADER_LAYOUT_SHADOW_TEX

#ifdef OBJECTSHADER_LAYOUT_PREPASS
#define PREPASS
#define OBJECTSHADER_USE_CLIPPLANE
#define OBJECTSHADER_USE_INSTANCEINDEX
#ifndef OBJECTSHADER_COMPILE_MS
#define OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER
#endif // OBJECTSHADER_COMPILE_MS
#endif // OBJECTSHADER_LAYOUT_SHADOW

#ifdef OBJECTSHADER_LAYOUT_PREPASS_TEX
#define PREPASS
#define OBJECTSHADER_USE_CLIPPLANE
#define OBJECTSHADER_USE_UVSETS
#define OBJECTSHADER_USE_DITHERING
#define OBJECTSHADER_USE_INSTANCEINDEX
#ifndef OBJECTSHADER_COMPILE_MS
#define OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER
#endif // OBJECTSHADER_COMPILE_MS
#endif // OBJECTSHADER_LAYOUT_SHADOW_TEX

// ★★★ GGMAX 3.35: the Super Quick layout - LAYOUT_COMMON minus TANGENT and minus COMMON.
//
// The 3.34 rungs cut the pixel shader down to almost nothing and measured the result: opaque
// object cost went 3.92 -> 2.39 ms, and the 2.39 that remained did NOT move when the pixel
// count was cut by 6.25x. The floor is vertex work and draw submission. But a pixel shader
// alone cannot reach it, because a PS input signature must be a SUBSET of the VS output -
// so as long as the cut-down pixel shaders kept LAYOUT_COMMON, the vertex shader still had
// to fetch, transform and EXPORT the tangent, the lightmap atlas UV, the vertex AO and the
// wetmap that none of them read.
//
// This layout drops those three interpolants (TANGENT float4, COMMON half2+float2 = 8
// components of ~25) and, through the 3.35 gating in VertexSurface::create, the four vertex
// fetches behind them. It is used by a matched VS/PS pair, so the signatures still agree.
//
// ★ OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER is kept deliberately, and it is the one thing in
// here that must not be dropped for speed. Upstream's own comment on it says the colour pass
// needs the same PRIMITIVE ORDER as the prepass or the depth comparison fails on Intel. The
// reorder is a dependent buffer load per vertex and it looks like an obvious saving; it is
// not, it is the thing that makes ComparisonFunc::EQUAL legal.
//
// ⚠ 3.35c correction: an earlier version of this comment said DISABLE_SVT here was "a saving
// rather than a hazard" and that texture streaming simply had no effect under Super Quick. Both
// halves were wrong. DISABLE_SVT switches the sampler off the residency-map path, which on a
// sparse material returns the WRONG TEXELS, and killing the streaming feedback made "Full"
// texture detail look worse than "Half". The layout is now explicitly exempted from DISABLE_SVT
// at the top of this file, and the feedback write is back.
#ifdef OBJECTSHADER_LAYOUT_GG_SUPERQUICK
#define OBJECTSHADER_USE_CLIPPLANE
#define OBJECTSHADER_USE_UVSETS
#define OBJECTSHADER_USE_COLOR
#define OBJECTSHADER_USE_NORMAL
#define OBJECTSHADER_USE_EMISSIVE
#define OBJECTSHADER_USE_INSTANCEINDEX
#ifndef OBJECTSHADER_COMPILE_MS
#define OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER // primitive order must match the prepass
#endif // OBJECTSHADER_COMPILE_MS
#endif // OBJECTSHADER_LAYOUT_GG_SUPERQUICK

#ifdef OBJECTSHADER_LAYOUT_COMMON
#define OBJECTSHADER_USE_CLIPPLANE
#define OBJECTSHADER_USE_UVSETS
#define OBJECTSHADER_USE_COLOR
#define OBJECTSHADER_USE_NORMAL
#define OBJECTSHADER_USE_TANGENT
#define OBJECTSHADER_USE_EMISSIVE
#define OBJECTSHADER_USE_INSTANCEINDEX
#define OBJECTSHADER_USE_COMMON
#ifndef OBJECTSHADER_COMPILE_MS
#define OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER // even though primitiveID is not exported, color pass required to have same primitive order on Intel GPU, otherwise depth mismatch occurs
#endif // OBJECTSHADER_COMPILE_MS
#endif // OBJECTSHADER_LAYOUT_COMMON

struct VertexInput
{
	uint vertexID : SV_VertexID;
	uint instanceID : SV_InstanceID;
	
#ifdef OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER
	uint GetPrimitiveID()
	{
		// For prepass the meshopt_generateProvokingIndexBuffer is used to emulate SV_PrimitiveID via provoking vertex
		return vertexID;
	}
#endif // OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER

	uint GetVertexID()
	{
#ifdef OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER
		// For prepass the meshopt_generateProvokingIndexBuffer is used to emulate SV_PrimitiveID via provoking vertex
		return bindless_buffers_uint[descriptor_index(GetMesh().ib_reorder)][vertexID];
#else
		return vertexID;
#endif // OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER
	}

	float4 GetPositionWind()
	{
		return bindless_buffers_float4[descriptor_index(GetMesh().vb_pos_wind)][GetVertexID()];
	}

	float4 GetUVSets()
	{
		[branch]
		if (GetMesh().vb_uvs < 0)
			return 0;
		return lerp(GetMesh().uv_range_min.xyxy, GetMesh().uv_range_max.xyxy, bindless_buffers_float4[descriptor_index(GetMesh().vb_uvs)][GetVertexID()]);
	}

	ShaderMeshInstancePointer GetInstancePointer()
	{
		if (push.instances >= 0)
			return bindless_buffers[descriptor_index(push.instances)].Load<ShaderMeshInstancePointer>(push.instance_offset + instanceID * sizeof(ShaderMeshInstancePointer));

		ShaderMeshInstancePointer poi;
		poi.init();
		return poi;
	}

	float2 GetAtlasUV()
	{
		[branch]
		if (GetMesh().vb_atl < 0)
			return 0;
		return bindless_buffers_float2[descriptor_index(GetMesh().vb_atl)][GetVertexID()];
	}

	half4 GetVertexColor()
	{
		[branch]
		if (GetMesh().vb_col < 0)
			return 1;
		return bindless_buffers_half4[descriptor_index(GetMesh().vb_col)][GetVertexID()];
	}
	
	float3 GetNormal()
	{
		[branch]
		if (GetMesh().vb_nor < 0)
			return 0;
		return bindless_buffers_float4[descriptor_index(GetMesh().vb_nor)][GetVertexID()].xyz;
	}

	float4 GetTangent()
	{
		[branch]
		if (GetMesh().vb_tan < 0)
			return 0;
		return bindless_buffers_float4[descriptor_index(GetMesh().vb_tan)][GetVertexID()];
	}

	ShaderMeshInstance GetInstance()
	{
		if (push.instances >= 0)
			return load_instance(GetInstancePointer().GetInstanceIndex());

		ShaderMeshInstance inst;
		inst.init();
		return inst;
	}

	half GetVertexAO()
	{
		[branch]
		if (GetInstance().vb_ao < 0)
			return 1;
		return bindless_buffers_half[NonUniformResourceIndex(descriptor_index(GetInstance().vb_ao))][GetVertexID()];
	}

	half GetWetmap()
	{
		//[branch]
		//if (GetInstance().vb_wetmap < 0)
		//	return 0;
		//return bindless_buffers_half[NonUniformResourceIndex(descriptor_index(GetInstance().vb_wetmap))][GetVertexID()];

		// There is something seriously bad with AMD driver's shader compiler as the above commented version works incorrectly and this works correctly but only for wetmap
		[branch]
		if (GetInstance().vb_wetmap >= 0)
			return bindless_buffers_half[NonUniformResourceIndex(descriptor_index(GetInstance().vb_wetmap))][GetVertexID()];
		return 0;
	}
};


// GG: a thin wire (#221, SHADERMATERIAL_OPTION_BIT_GG_THINWIRE): the radius it is drawn at, at a point. At least userdata.z
// pixels at its distance (userdata.y its own radius), so a far wire covers whole pixels whichever way the camera's jitter
// falls instead of breaking into dashes; drawn in its own colour, opaque, with its depth and motion, so the fog and haze shade
// it as they shade the ground behind and FSR 3.1 and the TAA move it as it moves; thinned to nothing over the last quarter
// of userdata.w, past which none of it is drawn (mixed toward the sky's colour it turned blue against the hills, 2026-11-30).
// While the wire moves across the screen the least radius rises toward userdata.x pixels (a material with no wind; 0 leaves
// it): a line under two render pixels wide keeps its place in FSR 3.1's history only while the camera is still, and in a
// turn it broke into dashes a few pixels long whatever the still radius (2026-12-12: at 15 pixels a frame a wire of 0.5
// kept 29% of its darkness, of 1.0 79%, of 1.25 93%)
// covered: how much of the width drawn the wire's own width is (1: drawn as wide as it is), for gg_thinwire_colour
float gg_thinwire_radius(in ShaderMaterial material, float3 P, out float covered)
{
	const ShaderCamera cam = GetCamera();
	const float d = distance(P, cam.position);
	const float pixel = d * 2.0 / (abs(cam.projection[1][1]) * (float)max(1u, cam.internal_resolution.y));
	const float far = asfloat(material.userdata.w);
	const float keep = far > 0 ? saturate((far - d) / (far * 0.25)) : 1;
	float least = f16tof32(material.userdata.z & 0xFFFF);
	const float moving = material.IsUsingWind() ? 0 : asfloat(material.userdata.x);
	[branch]
	if (moving > least)
	{
		const float4 now = mul(cam.view_projection, float4(P, 1));
		const float4 was = mul(cam.previous_view_projection, float4(P, 1));
		if (now.w > 0 && was.w > 0)
		{
			// the point's move over the screen in render pixels a frame; the two frames' jitter alone is under 1.5
			const float2 moved = (now.xy / now.w - was.xy / was.w) * 0.5 * float2(cam.internal_resolution);
			least = lerp(least, moving, smoothstep(1.5, 8.0, length(moved)));
		}
	}
	const float own = asfloat(material.userdata.y);
	const float drawn = max(own, least * pixel);
	covered = own / max(drawn, 1e-4);
	return drawn * keep;
}
#if defined(OBJECTSHADER_COMPILE_PS) && !defined(PREPASS) && !defined(TRANSPARENT) && !defined(ENVMAPRENDERING)
// GG: a thin wire's colour where it is drawn wider than it is: a wire a fifth of a pixel across drawn over whole pixels in its
// own black made the bundles seen from the air thick black ribbons (the user, 2026-12-26). It keeps the width, depth and
// motion that hold it steady, and shows its own colour only for the share it truly covers (raised to the power in the high
// half of userdata.z, 0 none of this) over what lies behind it: the last frame's picture (a quarter of the size) at twelve
// places round the pixel whose depth this frame is well behind the wire, each found where it stood in that frame, so the
// wire and its neighbours in the bundle don't feed back into it
float3 gg_thinwire_colour(in ShaderMaterial material, float3 P, float2 uv, float3 wire)
{
	const ShaderCamera cam = GetCamera();
	const float strength = f16tof32(material.userdata.z >> 16);
	float covered;
	gg_thinwire_radius(material, P, covered);
	if (strength <= 0 || covered >= 0.98 || cam.texture_refraction_index < 0)
		return wire;
	Texture2D<half4> last = bindless_textures_half4[descriptor_index(cam.texture_refraction_index)];
	uint2 size;
	last.GetDimensions(size.x, size.y);
	const float2 texel = 1.0 / (float2)size;
	static const float2 places[12] = {
		float2(3, 1), float2(-1, 3), float2(-3, -1), float2(1, -3),
		float2(5, -5), float2(5, 5), float2(-5, 5), float2(-5, -5),
		float2(10, 2), float2(-2, 10), float2(-10, -2), float2(2, -10)
	};
	static const float2 corners[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
	const float own = distance(P, cam.position);
	const float ownthen = mul(cam.previous_view_projection, float4(P, 1)).w;
	float4 sum = 0, loose = 0;
	for (uint i = 0; i < 12; ++i)
	{
		const float2 at = uv + places[i] * texel;
		if (any(at != saturate(at)))
			continue;
		const float3 there = reconstruct_position(at, texture_depth.SampleLevel(sampler_point_clamp, at, 0));
		if (distance(there, cam.position) <= own + 100 + own * 0.003)
			continue;
		const float4 was = mul(cam.previous_view_projection, float4(there, 1));
		if (was.w <= 0)
			continue;
		const float2 then = clipspace_to_uv(was.xy / was.w);
		if (any(then != saturate(then)))
			continue;
		const float4 seen = float4(last.SampleLevel(sampler_linear_clamp, then, 0).rgb, 1) * (i < 4 ? 1.0 : i < 8 ? 0.6 : 0.3);
		loose += seen;
		// nothing near in any of the picture that sample is made of (a roof's edge beside it, another wire)
		float nearest = compute_lineardepth(texture_depth_history.SampleLevel(sampler_point_clamp, then, 0));
		for (uint c = 0; c < 4; ++c)
			nearest = min(nearest, compute_lineardepth(texture_depth_history.SampleLevel(sampler_point_clamp, then + corners[c] * texel, 0)));
		if (nearest > ownthen + 100 + ownthen * 0.003)
			sum += seen;
	}
	if (sum.w <= 0)
		sum = loose;
	if (sum.w <= 0)
		return wire;
	return lerp(sum.rgb / sum.w, wire, pow(covered, strength));
}
#endif // OBJECTSHADER_COMPILE_PS && !PREPASS && !TRANSPARENT && !ENVMAPRENDERING

struct VertexSurface
{
	float4 position;
	float4 uvsets;
	float2 atlas;
	half4 color;
	float3 normal;
	float4 tangent;
	half ao;
	half wet;
	float3 gg_local; // GG: the position from the instance's own origin, turned and scaled as in the world
	float3 gg_origin; // GG: the instance's origin in the world

	inline void create(in ShaderMaterial material, in VertexInput input)
	{
		float4 pos_wind = input.GetPositionWind();
		position = float4(pos_wind.xyz, 1);
		normal = input.GetNormal();
		color = half4(material.GetBaseColor() * input.GetInstance().GetColor());
		{
			// GG: a negative dither is an LOD crossfade's LOD come in, showing by its value
			const half gg_d = input.GetInstancePointer().GetDither();
			color.a *= gg_d < 0 ? -gg_d : half(1 - gg_d);
		}

		[branch]
		if (material.IsUsingVertexColors())
		{
			color *= input.GetVertexColor();
		}

		// ★★★ GGMAX 3.35d: skip the loads the Super Quick layout has nowhere to put.
		//
		// ★ Scoped to that ONE layout on purpose. The first version of this gated on
		// OBJECTSHADER_USE_COMMON, which also changed the Z-prepass and shadow vertex shaders - and
		// measured as exactly nothing (Prepass Objects 1.23-1.48 ms either way), because DXC was
		// already dead-code-eliminating loads whose results those layouts never export. A change
		// worth zero that alters one half of the depth-EQUAL contract, on hardware I cannot test,
		// is a bad trade. Here it is worth having only because I would rather not depend on DCE
		// surviving a future compiler for the one path that exists to be fast.
		//
		// Nothing in this block feeds `position`. The chain is
		//     GetPositionWind() -> mul(instance.transform) -> sample_wind
		// and SV_Position is `precise`, which is what already lets the prepass VS and the main VS -
		// two DIFFERENT compiled binaries - agree closely enough for ComparisonFunc::EQUAL.
#ifndef OBJECTSHADER_LAYOUT_GG_SUPERQUICK
		[branch]
		if (material.IsUsingVertexAO())
		{
			ao = input.GetVertexAO();
		}
		else
		{
			ao = 1;
		}
#else
		ao = 1;
#endif // !OBJECTSHADER_LAYOUT_GG_SUPERQUICK

		normal = mul(input.GetInstance().transformRaw.GetMatrixAdjoint(), normal);
		normal = any(normal) ? normalize(normal) : 0;

		// GGMAX 3.35d: the tangent is a float4 fetch plus an adjoint matrix multiply and a
		// normalize. The Super Quick layout has no TANGENT interpolant and no shader that reads one.
#ifndef OBJECTSHADER_LAYOUT_GG_SUPERQUICK
		tangent = input.GetTangent();
		tangent.xyz = mul(input.GetInstance().transformRaw.GetMatrixAdjoint(), tangent.xyz);
		tangent.xyz = any(tangent.xyz) ? normalize(tangent.xyz) : 0;
		// GG: a mirrored part (a frame with a negative scale) turns the texture's v over against the cross of the two
		if (determinant((float3x3)input.GetInstance().transformRaw.GetMatrix()) < 0)
			tangent.w = -tangent.w;
#else
		tangent = 0;
#endif // !OBJECTSHADER_LAYOUT_GG_SUPERQUICK

		uvsets = input.GetUVSets();
		uvsets.xy = mad(uvsets.xy, material.texMulAdd.xy, material.texMulAdd.zw);
		uvsets.xy += input.GetInstance().padding.xy; // GG: the object's own texture offset (ObjectComponent::gg_texOffset)

		// GGMAX 3.35d: the lightmap atlas UV. Super Quick has no lightmapping.
#ifndef OBJECTSHADER_LAYOUT_GG_SUPERQUICK
		atlas = input.GetAtlasUV();
#else
		atlas = 0;
#endif // !OBJECTSHADER_LAYOUT_GG_SUPERQUICK

		{
			const float4x4 gg_matrix = input.GetInstance().transform.GetMatrix();
			gg_local = mul((float3x3)gg_matrix, position.xyz);
			gg_origin = gg_matrix._m03_m13_m23;
		}
		position = mul(input.GetInstance().transform.GetMatrix(), position);

		// GGMAX 3.35d: the wetmap. Note GetWetmap carries an upstream comment about an AMD driver
		// miscompile, so the shape of the call is left exactly as it is - this only decides whether
		// it is reached.
#ifndef OBJECTSHADER_LAYOUT_GG_SUPERQUICK
		wet = input.GetWetmap();
#else
		wet = 0;
#endif // !OBJECTSHADER_LAYOUT_GG_SUPERQUICK

#ifndef DISABLE_WIND
		[branch]
		if (material.IsUsingWind())
		{
			// GGMAX 3.57 GG-scaled object wind; 3.58b per-material variant for entity trees.
			// pos_wind.xyz is still OBJECT space here (it is transformed at :404 into `position`),
			// which is what lets the height ramp be computed without a wind-weight vertex stream.
			const float ggMatWind = asfloat(material.userdata.x);
			float ggWeight = pos_wind.w;
			[branch]
			if (ggMatWind > 0)
			{
				ggWeight = gg_tree_wind_weight(pos_wind.y, input.GetInstance().transform.GetMatrix()[1][1]);
			}
			// GGMAX (Lee 11-05): the sway is per TREE now - looked up at the instance origin (see globals.hlsli)
			const float3 gg_sway = sample_wind_object(gg_instance_origin(input.GetInstance().transformRaw), ggWeight, gg_tree_wind_amplitude(ggMatWind));
			position.xyz += gg_sway;
			gg_local += gg_sway;
		}
#endif // DISABLE_WIND

		// GG: a thin wire's tube pushed out along its normals (they point out from its middle line) to the radius it is drawn
		// at (#221; to nothing far off); the same in the depth prepass and the main pass (the camera is the same in both)
		[branch]
		if (gg_is_cloth(material))
		{
			float3 ggLean, ggSwing;
			[branch]
			if (gg_is_garment(material)) // (#342)
			{
				ggSwing = gg_garment_sway(material, position.xyz, pos_wind.w, input.GetUVSets().zw, false, normal, tangent.xyz);
				normal = normalize(normal);
				tangent.xyz = any(tangent.xyz) ? normalize(tangent.xyz) : 0;
			}
			else
			{
				ggSwing = gg_cloth_sway(material, position.xyz, pos_wind.w, input.GetUVSets().zw, false, ggLean);
				normal = gg_cloth_normal(material, normal, ggLean);
			}
			position.xyz += ggSwing;
			gg_local += ggSwing;
		}
		else if (material.GetOptions() & SHADERMATERIAL_OPTION_BIT_GG_THINWIRE)
		{
			float ggCovered;
			const float3 gg_out = normal * (gg_thinwire_radius(material, position.xyz, ggCovered) - asfloat(material.userdata.y));
			position.xyz += gg_out;
			gg_local += gg_out;
		}
	}
};

struct PixelInput
{
	precise float4 pos : SV_Position;

#ifdef OBJECTSHADER_USE_CLIPPLANE
	float clip : SV_ClipDistance0;
#endif // OBJECTSHADER_USE_CLIPPLANE

#if defined(OBJECTSHADER_USE_INSTANCEINDEX) || defined(OBJECTSHADER_USE_DITHERING) || defined(OBJECTSHADER_USE_CAMERAINDEX)
	uint poi : INSTANCEPOINTER;
#endif // OBJECTSHADER_USE_INSTANCEINDEX || OBJECTSHADER_USE_DITHERING || OBJECTSHADER_USE_CAMERAINDEX

#if defined(PREPASS) && !defined(OBJECTSHADER_COMPILE_MS)
	uint primitiveID : PRIMITIVEID;
#endif // defined(PREPASS) && !defined(OBJECTSHADER_COMPILE_MS)

#ifdef OBJECTSHADER_USE_UVSETS
	float4 uvsets : UVSETS;
#endif // OBJECTSHADER_USE_UVSETS

#ifdef OBJECTSHADER_USE_TANGENT
	float4 tan : TANGENT;
#endif // OBJECTSHADER_USE_TANGENT

#ifdef OBJECTSHADER_USE_NORMAL
	float3 nor : NORMAL;
#endif // OBJECTSHADER_USE_NORMAL

#ifdef OBJECTSHADER_USE_COMMON
	half2 ao_wet : COMMON;
	float2 atl : ATLAS;
#endif // OBJECTSHADER_USE_COMMON

#ifdef OBJECTSHADER_USE_COLOR
	half4 color : COLOR;
#endif // OBJECTSHADER_USE_COLOR

#if !defined(OBJECTSHADER_COMPILE_PS) && !defined(OBJECTSHADER_COMPILE_MS)
#ifdef OBJECTSHADER_USE_RENDERTARGETARRAYINDEX
	uint RTIndex : SV_RenderTargetArrayIndex;
#endif // OBJECTSHADER_USE_RENDERTARGETARRAYINDEX
#ifdef OBJECTSHADER_USE_VIEWPORTARRAYINDEX
	uint VPIndex : SV_ViewportArrayIndex;
#endif // OBJECTSHADER_USE_VIEWPORTARRAYINDEX
#endif // !defined(OBJECTSHADER_COMPILE_PS) && !defined(OBJECTSHADER_COMPILE_MS)

#ifdef OBJECTSHADER_USE_INSTANCEINDEX
	inline uint GetInstanceIndex()
	{
		ShaderMeshInstancePointer pointer;
		pointer.data = poi;
		return pointer.GetInstanceIndex();
	}
#endif // OBJECTSHADER_USE_INSTANCEINDEX

#ifdef OBJECTSHADER_USE_DITHERING
	inline half GetDither()
	{
		ShaderMeshInstancePointer pointer;
		pointer.data = poi;
		return pointer.GetDither();
	}
#endif // OBJECTSHADER_USE_DITHERING

#ifdef OBJECTSHADER_USE_CAMERAINDEX
	inline uint GetCameraIndex()
	{
		ShaderMeshInstancePointer pointer;
		pointer.data = poi;
		return pointer.GetCameraIndex();
	}
#endif // OBJECTSHADER_USE_CAMERAINDEX
	
#ifdef OBJECTSHADER_USE_UVSETS
	inline float4 GetUVSets()
	{
		return uvsets;
	}
#endif // OBJECTSHADER_USE_UVSETS

	inline float3 GetPos3D()
	{
#ifdef OBJECTSHADER_USE_CAMERAINDEX
		ShaderCamera camera = GetCameraIndexed(GetCameraIndex());
#else
		ShaderCamera camera = GetCamera();
#endif // OBJECTSHADER_USE_CAMERAINDEX

		return camera.screen_to_world(pos);
	}

	inline float3 GetViewVector()
	{
#ifdef OBJECTSHADER_USE_CAMERAINDEX
		ShaderCamera camera = GetCameraIndexed(GetCameraIndex());
#else
		ShaderCamera camera = GetCamera();
#endif // OBJECTSHADER_USE_CAMERAINDEX

		return camera.screen_to_nearplane(pos) - GetPos3D(); // ortho support, cannot use cameraPos!
	}
};

PixelInput vertex_to_pixel_export(VertexInput input)
{
	VertexSurface surface;
	surface.create(GetMaterial(), input);

	PixelInput Out;
	
	Out.pos = surface.position;

#ifdef OBJECTSHADER_USE_CAMERAINDEX
	ShaderCamera camera = GetCameraIndexed(input.GetInstancePointer().GetCameraIndex());
#else
	ShaderCamera camera = GetCamera();
#endif // OBJECTSHADER_USE_CAMERAINDEX
	
#if defined(PREPASS) && defined(OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER)
	Out.primitiveID = input.GetPrimitiveID();
#endif // defined(PREPASS) && defined(OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER)

#ifndef OBJECTSHADER_USE_NOCAMERA
	// GG: placed from the eye, by the camera's rotation and projection. The view-projection's last row holds the eye's place
	// times the zoom, a float that far from the origin steps by 1/32 there, and the upscaler's sub-pixel shift rounds it
	// another way every frame: at Hanoi a scope at 5.5x was drawn up to 8 pixels to one side and back, 17 frames a round
	[branch]
	if (camera.options & SHADERCAMERA_OPTION_GG_EYE_RELATIVE)
	{
		const float3 gg_rel = surface.gg_local + (surface.gg_origin - camera.position);
		Out.pos = mul(camera.projection, float4(mul((float3x3)camera.view, gg_rel), 1));
	}
	else
	{
		Out.pos = mul(camera.view_projection, Out.pos);
	}
#endif // OBJECTSHADER_USE_NOCAMERA

#ifdef OBJECTSHADER_USE_CLIPPLANE
	Out.clip = dot(surface.position, camera.clip_plane);
#endif // OBJECTSHADER_USE_CLIPPLANE

#if defined(OBJECTSHADER_USE_INSTANCEINDEX) || defined(OBJECTSHADER_USE_DITHERING) || defined(OBJECTSHADER_USE_CAMERAINDEX)
	Out.poi = input.GetInstancePointer().data;
#endif // OBJECTSHADER_USE_INSTANCEINDEX || OBJECTSHADER_USE_DITHERING || OBJECTSHADER_USE_CAMERAINDEX

#ifdef OBJECTSHADER_USE_COLOR
	Out.color = surface.color;
#endif // OBJECTSHADER_USE_COLOR

#ifdef OBJECTSHADER_USE_UVSETS
	Out.uvsets = surface.uvsets;
#endif // OBJECTSHADER_USE_UVSETS

#ifdef OBJECTSHADER_USE_NORMAL
	Out.nor = surface.normal;
#endif // OBJECTSHADER_USE_NORMAL

#ifdef OBJECTSHADER_USE_COMMON
	Out.atl = surface.atlas;
	Out.ao_wet = half2(surface.ao, surface.wet);
#endif // OBJECTSHADER_USE_COMMON

#ifdef OBJECTSHADER_USE_TANGENT
	Out.tan = surface.tangent;
#endif // OBJECTSHADER_USE_TANGENT

#if !defined(OBJECTSHADER_COMPILE_PS) && !defined(OBJECTSHADER_COMPILE_MS)
#ifdef OBJECTSHADER_USE_RENDERTARGETARRAYINDEX
	Out.RTIndex = camera.output_index;
#endif // OBJECTSHADER_USE_RENDERTARGETARRAYINDEX
#ifdef OBJECTSHADER_USE_VIEWPORTARRAYINDEX
	Out.VPIndex = camera.output_index;
#endif // OBJECTSHADER_USE_VIEWPORTARRAYINDEX
#endif // !defined(OBJECTSHADER_COMPILE_PS) && !defined(OBJECTSHADER_COMPILE_MS)

	return Out;
}


// OBJECT SHADER PROTOTYPE
///////////////////////////

#ifdef OBJECTSHADER_COMPILE_VS

// Vertex shader base:
PixelInput main(VertexInput input)
{
	return vertex_to_pixel_export(input);
}

#endif // OBJECTSHADER_COMPILE_VS


#ifdef OBJECTSHADER_COMPILE_PS

// Possible switches:
//	PREPASS				-	assemble object shader for depth prepass rendering
//	DEPTHONLY			-	assemble object shader for depth prepass rendering with no return
//	TRANSPARENT			-	assemble object shader for tiled forward transparent rendering
//	ENVMAPRENDERING		-	modify object shader for envmap rendering
//	PLANARREFLECTION	-	include planar reflection sampling
//	PARALLAXOCCLUSIONMAPPING					-	include parallax occlusion mapping computation
//	WATER				-	include specialized water shader code
//  ... and other material type specific defines

#if defined(__PSSL__) && defined(PREPASS) && !defined(DEPTHONLY)
#pragma PSSL_target_output_format (target 0 FMT_32_R)
#endif // __PSSL__ && PREPASS

#ifdef DISABLE_ALPHATEST
#define APPEND_COVERAGE_OUTPUT
#else
#define APPEND_COVERAGE_OUTPUT , out uint coverage : SV_Coverage
#endif // DISABLE_ALPHATEST

// GG: true when p lies inside one of the vehicles' boxes a plant is clipped in (FrameCB gg_killbox_clip, as the grass kill
// boxes of hairparticle_simulateCS.hlsl GGInShape: the centre and the cos of the yaw, then the half sizes and the sin)
inline bool GGInKillBoxClip(float3 p)
{
	const uint count = min(GetFrame().gg_killbox_clip_count & 0xFFu, (uint)GG_KILLBOX_CLIP_MAX);
	for (uint i = 0; i < count; ++i)
	{
		const float4 c = GetFrame().gg_killbox_clip[i * 2];
		const float4 h = GetFrame().gg_killbox_clip[i * 2 + 1];
		const float3 d = p - c.xyz;
		const float3 local = float3(d.x * c.w - d.z * h.w, d.y, d.x * h.w + d.z * c.w);
		if (all(abs(local) <= h.xyz))
			return true;
	}
	return false;
}

// GG: true when the line from a plant piece's foot to p touches one of those boxes: a piece standing under a car goes whole,
// and one reaching across it goes from where it meets the car on, so no tip is left hanging in the air past it. The boxes
// reach GG_KILLBOX_CLIP_BELOW further down, as a car's body starts above the ground its wheels stand on
static const float GG_KILLBOX_CLIP_BELOW = 48.0;
inline bool GGKillBoxClipPiece(float3 foot, float3 p)
{
	const uint count = min(GetFrame().gg_killbox_clip_count & 0xFFu, (uint)GG_KILLBOX_CLIP_MAX);
	for (uint i = 0; i < count; ++i)
	{
		const float4 c = GetFrame().gg_killbox_clip[i * 2];
		const float4 h = GetFrame().gg_killbox_clip[i * 2 + 1];
		const float3 da = foot - c.xyz;
		const float3 db = p - c.xyz;
		const float3 a = float3(da.x * c.w - da.z * h.w, da.y, da.x * h.w + da.z * c.w);
		const float3 b = float3(db.x * c.w - db.z * h.w, db.y, db.x * h.w + db.z * c.w);
		const float3 lo = float3(-h.x, -h.y - GG_KILLBOX_CLIP_BELOW, -h.z);
		float3 d = b - a;
		d = select(abs(d) < 0.001, 0.001, d);
		const float3 t0 = (lo - a) / d;
		const float3 t1 = (h.xyz - a) / d;
		const float3 tn = min(t0, t1);
		const float3 tf = max(t0, t1);
		const float enter = max(tn.x, max(tn.y, tn.z));
		const float leave = min(tf.x, min(tf.y, tf.z));
		if (enter <= leave && leave >= 0 && enter <= 1)
			return true;
	}
	return false;
}

#ifdef EARLY_DEPTH_STENCIL
[earlydepthstencil]
#endif // EARLY_DEPTH_STENCIL

// entry point:
#ifdef PREPASS
#ifdef DEPTHONLY
void main(PixelInput input APPEND_COVERAGE_OUTPUT)
#else
uint main(PixelInput input APPEND_COVERAGE_OUTPUT) : SV_Target
#endif // DEPTHONLY
#else
float4 main(PixelInput input, in bool is_frontface : SV_IsFrontFace APPEND_COVERAGE_OUTPUT) : SV_Target
#endif // PREPASS


// Pixel shader base:
{
#ifdef OBJECTSHADER_USE_CAMERAINDEX
	ShaderCamera camera = GetCameraIndexed(input.GetCameraIndex());
#else
	ShaderCamera camera = GetCamera();
#endif // OBJECTSHADER_USE_CAMERAINDEX

	const min16uint2 pixel = input.pos.xy; // no longer pixel center!
	const float2 ScreenCoord = input.pos.xy * camera.internal_resolution_rcp; // use pixel center!
	
	Surface surface;
	surface.init();
	surface.P = input.GetPos3D();
	surface.V = input.GetViewVector();
	float dist = length(surface.V);
	surface.V /= dist;
	
#ifdef OBJECTSHADER_USE_UVSETS
	float4 uvsets = input.GetUVSets();
#endif // OBJECTSHADER_USE_UVSETS

#ifdef TILEDFORWARD
	// ★★★ GGMAX 3.35c: RESTORED. 3.34 removed this from the Super Quick rungs as a per-pixel
	// saving, and it cost more than it bought: this write is how the texture streamer learns which
	// mip levels a material needs. Without it a full-resolution texture never gets its high mips and
	// stays blurred, which made "Full" look worse than "Half" in the Texture Detail dropdown.
	//
	// ★ A performance mode may make things cheaper. It may not quietly overrule a setting the user
	// chose - and Texture Detail is precisely that setting.
	write_mipmap_feedback(push.materialIndex, ddx_coarse(uvsets), ddy_coarse(uvsets));
#endif // TILEDFORWARD

#ifdef OBJECTSHADER_USE_INSTANCEINDEX
	ShaderMeshInstance meshinstance = load_instance(input.GetInstanceIndex());
#endif // OBJECTSHADER_USE_INSTANCEINDEX

	ShaderMaterial material = GetMaterial();


#ifdef OBJECTSHADER_USE_NORMAL
#ifndef PREPASS
	// GGMAX BR-0067: the triangle's own normal towards the viewer (derivatives taken here, outside the branch)
	const float3 gg_geonormal = cross(ddx(surface.P), ddy(surface.P));
#endif // PREPASS
	if (is_frontface == false)
	{
		input.nor = -input.nor;
#ifndef PREPASS
		surface.gg_backface_geonormal = (half3)(normalize(gg_geonormal) * (dot(gg_geonormal, surface.V) < 0 ? -1.0 : 1.0));
#endif // PREPASS
	}
	surface.N = normalize(input.nor);
	surface.facenormal = surface.N;
#ifndef PREPASS
	if (GetFrame().options & OPTION_BIT_DEBUG_NORMAL_VIS)
	{
		return float4(surface.facenormal * 0.5 + 0.5, 1.0);
	}
#endif
#endif // OBJECTSHADER_USE_NORMAL

#ifdef OBJECTSHADER_USE_COMMON
	surface.occlusion = input.ao_wet.x;
#endif // OBJECTSHADER_USE_COMMON

#ifdef OBJECTSHADER_USE_TANGENT
	surface.T = input.tan;
	surface.T.w = surface.T.w < 0 ? -1 : 1;
	half3 bitangent = cross(surface.T.xyz, input.nor) * surface.T.w;
	float3x3 TBN = float3x3(surface.T.xyz, bitangent, input.nor); // unnormalized TBN! http://www.mikktspace.com/
	
	surface.T.xyz = normalize(surface.T.xyz);

#ifndef PREPASS
	// GGMAX 1.62: tangent-frame visualization (harness SET_TANGENTVIS) — per-frame stability
	// forensics for the skinned normal-map flicker. Early-out with raw data as color.
	[branch]
	switch (GetFrame().gg_debugvis)
	{
	case 1: return float4(surface.T.xyz * 0.5 + 0.5, 1);                       // world tangent
	case 2: return float4(normalize(input.nor) * 0.5 + 0.5, 1);                // vertex normal
	case 4: return surface.T.w < 0 ? float4(1, 0, 0, 1) : float4(0, 1, 0, 1);  // handedness
	case 16: return float4(frac(surface.P * 0.05), 1);                         // world-position grid (skinned vertex stability)
	default: break;
	}
	// GG: the Wicked terrain's shading priced (SET_TANGENTVIS 50-52): 52 its chunks a flat colour, no texture reads, unlit
	[branch]
	if (GetFrame().gg_debugvis == 52 && material.IsGGTerrain())
		return float4(0.25, 0.32, 0.18, 1);
	// GG: 62, normal maps read as before 2026-12-26: the ground's by the chunks' diagonal tangents, a model's by one handedness
	[branch]
	if (GetFrame().gg_debugvis == 62)
	{
		if (material.IsGGTerrain())
			surface.T = half4(normalize(float3(1, (input.nor.z - input.nor.x) / max(0.01, input.nor.y), -1)), 1);
		else
			surface.T.w = -1;
		TBN = float3x3(surface.T.xyz, cross(surface.T.xyz, input.nor) * surface.T.w, input.nor);
	}
#endif // PREPASS

#ifdef PARALLAXOCCLUSIONMAPPING
	[branch]
	if (material.textures[DISPLACEMENTMAP].IsValid())
	{
		Texture2D<half4> tex = bindless_textures_half4[descriptor_index(material.textures[DISPLACEMENTMAP].texture_descriptor)];
		float2 uv = material.textures[DISPLACEMENTMAP].GetUVSet() == 0 ? uvsets.xy : uvsets.zw;
		float2 uv_dx = ddx_coarse(uv);
		float2 uv_dy = ddy_coarse(uv);

		ParallaxOcclusionMapping_Impl(
			uvsets,
			surface.V,
			TBN,
			material.GetParallaxOcclusionMapping(),
			tex,
			uv,
			uv_dx,
			uv_dy
		);
	}
#endif // PARALLAXOCCLUSIONMAPPING

#endif // OBJECTSHADER_USE_TANGENT


#ifdef OBJECTSHADER_USE_UVSETS

#ifndef PREPASS
	// GGMAX 1.62b tangent-vis: FINAL UV of the basecolor lookup (post-parallax), animation live.
	// 6 = raw frac(uv) as RG. 7 = frac(uv*64) amplified grid — one 8-bit gray step = uv shift of
	// ~6e-5 (~1/8 texel at 2048), so even sub-texel per-frame UV drift shows as pattern crawl.
	[branch]
	switch (GetFrame().gg_debugvis)
	{
	case 6:
	{
		float2 gg_uv = material.textures[BASECOLORMAP].GetUVSet() == 0 ? uvsets.xy : uvsets.zw;
		return float4(frac(gg_uv), 0, 1);
	}
	case 7:
	{
		float2 gg_uv = material.textures[BASECOLORMAP].GetUVSet() == 0 ? uvsets.xy : uvsets.zw;
		return float4(frac(gg_uv * 64.0), 0, 1);
	}
	default: break;
	}
#endif // PREPASS

	// GG: worn paving (#306): each stone shows the face of another of its tile, sampled with the paving's own gradients (the
	// place in the tile jumps from stone to stone); aged below, once its maps are sampled
#if !defined(PREPASS) && !defined(TRANSPARENT) && !defined(ENVMAPRENDERING) && !defined(GG_SUPERQUICK) && !defined(WATER) && !defined(INTERIORMAPPING)
#define GG_PAVEWEAR
	const bool gg_pave = material.IsGGPave();
	const float4 gg_pave_dx = ddx(uvsets), gg_pave_dy = ddy(uvsets);
	const float gg_pave_texel = sqrt(length(cross(ddx(surface.P), ddy(surface.P))));
	GGPaveStone gg_pave_at = (GGPaveStone)0;
	float4 gg_pave_uv = uvsets;
	float2 gg_pave_here = uvsets.xy;	// where the eye meets it, its joints sunk (#237)
	float gg_pave_dark = 1;
	[branch]
	if (gg_pave)
	{
#ifdef OBJECTSHADER_USE_TANGENT
		gg_pave_here = gg_pave_parallax(uvsets.xy, surface.V, surface.T.xyz, normalize(TBN[1]), normalize(input.nor), GetSunDirection(), dist, material.userdata, gg_pave_dark);
#endif // OBJECTSHADER_USE_TANGENT
		gg_pave_uv = gg_pave_stone(gg_pave_here, material.userdata, gg_pave_at).xyxy;
	}
	bool gg_moved = gg_pave;	// its maps read away from its own coordinates, by their own gradients
	float gg_relief_dark = 1;
	[branch]
	if (GetFrame().gg_ground_depth > 0 && dist < 560 && material.IsGGTerrain() && material.textures[SURFACEMAP].IsValid())
	{
		gg_pave_uv = gg_ground_relief(material, sampler_objectshader, uvsets.xy, gg_pave_dx.xy, gg_pave_dy.xy, surface.V, normalize(input.nor), GetSunDirection(), dist, gg_relief_dark).xyxy;
		gg_moved = true;
	}
#endif // GG_PAVEWEAR

#if !defined(INTERIORMAPPING) && !defined(GG_SQ_FLAT)
	// GGMAX 3.34: GG_SQ_FLAT is the no-texture rung and skips this. Nothing downstream of it in
	// that rung reads a texture either, so the whole sampler path drops out of the shader.
	[branch]
#ifdef PREPASS
	if (material.textures[BASECOLORMAP].IsValid())
#else
	if (material.textures[BASECOLORMAP].IsValid() && (GetFrame().options & OPTION_BIT_DISABLE_ALBEDO_MAPS) == 0 && !(GetFrame().gg_debugvis == 50 && material.IsGGTerrain())) // GG: 50, the terrain's texture reads skipped
#endif // PREPASS
	{
#ifdef GG_PAVEWEAR
		[branch]
		if (gg_moved)
			surface.baseColor *= material.textures[BASECOLORMAP].SampleGrad(sampler_objectshader, gg_pave_uv, gg_pave_dx, gg_pave_dy);
		else
#endif // GG_PAVEWEAR
		surface.baseColor *= material.textures[BASECOLORMAP].Sample(sampler_objectshader, uvsets);
	}
#endif // !INTERIORMAPPING && !GG_SQ_FLAT
	
#if defined(PREPASS) || defined(TRANSPARENT)
	[branch]
	if (material.textures[TRANSPARENCYMAP].IsValid())
	{
		surface.baseColor.a *= material.textures[TRANSPARENCYMAP].Sample(sampler_objectshader, uvsets).r;
	}
#endif // PREPASS || TRANSPARENT

#endif // OBJECTSHADER_USE_UVSETS


#ifdef OBJECTSHADER_USE_COLOR
	surface.baseColor *= input.color;
#endif // OBJECTSHADER_USE_COLOR

#if defined(GG_SQ_FLAT) || defined(GG_SQ_AMBIENT)
	// ★★★ GGMAX 3.34: Super Quick rungs 1 and 2 end here.
	//
	// GetAmbient is one SampleLevel of the global probe cube at its LAST mip - a 1x1 texel that
	// every wave in the frame hits, so it is cache-resident after the first pixel. The sun term is
	// two constant-buffer reads and a dot product. Together they cost a handful of ALU, and they
	// are what stops the scene being a silhouette: shapes still read, the sky still lights them
	// from the right side, and the material still has its own colour.
	//
	// ★ No fog on the FLAT rung deliberately. ApplyFog is cheap but not free, and FLAT exists to be
	// the floor - the one number that says how much of Opaque Scene is not pixel shading at all.
	{
		// The scale is not free-hand: it mirrors what the real path does to a directional light.
		// light_directional accumulates light_color * NdotL into direct.diffuse, ApplyLighting then
		// divides direct.diffuse by PI and multiplies by surface.albedo. Dropping the /PI here made
		// the first build render pure white - three times over-exposed, plus bloom on top.
		//
		// ★ The 0.45 is a real albedo. surface.baseColor on this rung is the material colour with no
		// texture, and GameGuru materials are overwhelmingly white - a perfect-white diffuse surface
		// under a real sun is snow, and the scene washes out with no shape left to look at. Real
		// surfaces sit around 0.2-0.5. This is the one number here that is a judgement rather than a
		// derivation, and it only affects how the diagnostic rung LOOKS, never what it costs.
		const half3 gg_ambient = GetAmbient(surface.N);
		const half gg_ndl = saturate(dot(surface.N, GetSunDirection()));
		half4 gg_color = surface.baseColor;
#ifdef GG_SQ_FLAT
		gg_color.rgb *= 0.45;
#endif // GG_SQ_FLAT
		gg_color.rgb *= gg_ambient + GetSunColor() * gg_ndl * (1.0 / PI);
#ifdef GG_SQ_AMBIENT
		ApplyFog(dist, surface.V, gg_color);
#endif // GG_SQ_AMBIENT
		return saturateMediump(gg_color);
	}
#endif // GG_SQ_FLAT || GG_SQ_AMBIENT

#ifndef PREPASS
	// GGMAX 1.62b tangent-vis: albedo-chain contributors
	[branch]
	switch (GetFrame().gg_debugvis)
	{
#ifdef OBJECTSHADER_USE_UVSETS
	case 8:  // raw basecolor texture sample
		if (material.textures[BASECOLORMAP].IsValid())
			return float4(material.textures[BASECOLORMAP].Sample(sampler_objectshader, uvsets).rgb, 1);
		return float4(1, 0, 1, 1); // magenta = no basecolor map
#endif
	case 9: return float4(surface.baseColor.rgb, 1);                            // final albedo input (x material & vertex color)
#ifdef OBJECTSHADER_USE_COLOR
	case 14: return float4(input.color.rgb, 1);                                 // vertex color
#endif
	default: break;
	}
#endif // PREPASS

#ifndef WATER
#if defined(OBJECTSHADER_USE_TANGENT) && !defined(GG_SUPERQUICK) // GGMAX 3.34: no normal mapping on the Super Quick rungs
	[branch]
	if (material.textures[NORMALMAP].IsValid() && !(GetFrame().gg_debugvis == 50 && material.IsGGTerrain())) // GG: 50 skips it on the terrain
	{
#ifdef GG_PAVEWEAR
		[branch]
		if (gg_moved)
			surface.bumpColor = half3(material.textures[NORMALMAP].SampleGrad(sampler_objectshader, gg_pave_uv, gg_pave_dx, gg_pave_dy).rg, 1);
		else
#endif // GG_PAVEWEAR
		surface.bumpColor = half3(material.textures[NORMALMAP].Sample(sampler_objectshader, uvsets).rg, 1);
		surface.bumpColor = surface.bumpColor * 2 - 1;
		// GGMAX 1.63: do NOT pre-scale rg by normal strength here — see the apply site below.
		// Pre-scaling pushes the normal near-parallel to the surface at strength>1, where
		// sub-texel sample drift under animation swings it wildly (the "boiling texture"
		// character shimmer, churn-proven 3x calmer at DX11 semantics).
	}
#endif // OBJECTSHADER_USE_TANGENT
#endif // WATER

	surface.layerMask = material.layerMask & meshinstance.layerMask;
	surface.lightMask = meshinstance.layerMask;


	half4 surfaceMap = 1;
	// GGMAX 3.34: Super Quick leaves surfaceMap at 1. The IsUsingSpecularGlossinessWorkflow block
	// below then multiplies in the material's constant roughness / metalness / reflectance, so the
	// surface is still described correctly - just uniformly over the mesh instead of per texel.
#if defined(OBJECTSHADER_USE_UVSETS) && !defined(GG_SUPERQUICK)
	[branch]
	if (material.textures[SURFACEMAP].IsValid() && !(GetFrame().gg_debugvis == 50 && material.IsGGTerrain())) // GG: 50 skips it on the terrain
	{
#ifdef GG_PAVEWEAR
		[branch]
		if (gg_moved)
			surfaceMap = material.textures[SURFACEMAP].SampleGrad(sampler_objectshader, gg_pave_uv, gg_pave_dx, gg_pave_dy);
		else
#endif // GG_PAVEWEAR
		surfaceMap = material.textures[SURFACEMAP].Sample(sampler_objectshader, uvsets);
		// GG (#237): the ground's height is in its alpha
		if (GetFrame().gg_ground_depth >= 0 && material.IsGGTerrain())
			surfaceMap.a = GG_GROUND_REFLECTANCE;
	}
#ifdef GG_PAVEWEAR
	surface.baseColor.rgb *= gg_relief_dark;
#endif // GG_PAVEWEAR
#ifdef GG_PAVEWEAR
	[branch]
	if (gg_pave)
	{
		float3 gg_pave_colour = surface.baseColor.rgb;
		float3 gg_pave_bump = surface.bumpColor;
		float4 gg_pave_surface = surfaceMap;
		gg_pave_age(gg_pave_at, gg_pave_here, surface.P, input.nor.y, gg_pave_texel, material.userdata, gg_pave_colour, gg_pave_bump, gg_pave_surface);
		gg_pave_colour *= gg_pave_dark;
		surface.baseColor.rgb = half3(gg_pave_colour);
		surface.bumpColor = half3(gg_pave_bump);
		surfaceMap = half4(gg_pave_surface);
	}
#endif // GG_PAVEWEAR
#endif // OBJECTSHADER_USE_UVSETS && !GG_SUPERQUICK

#ifdef OBJECTSHADER_USE_EMISSIVE
	// Emissive map:
	// ★★★ GGMAX 3.35c: Super Quick emits NOTHING. This fixes a defect SHIPPED IN 3.34.
	//
	// 3.34 kept the emissive constant and dropped only the emissive MAP, with a comment reasoning
	// that the constant was free and that "a glowing material that went black would look broken".
	// That reasoning was exactly backwards. The constant is not the glow - the MAP is. GameGuru
	// content carries a white emissive constant and a mostly-black emissive map, so keeping one
	// without the other turned every surface in the level into a full-brightness emitter.
	//
	// ApplyLighting adds emissiveColor onto the final colour with nothing to bound it, so the frame
	// went to a white veil - over the sky and the water too, which is why it read as an exposure or
	// NaN fault rather than as a material fault.
	//
	// ★ Found with debugvis 15 (emissive), which showed the entire scene at 1.0. Two earlier
	// theories - metalness and then roughness - were both wrong, and both were arrived at by
	// READING the code. The channel views settled it in one screenshot.
	//
	// ⚠ The general rule this belongs to: when a fast path drops a TEXTURE, it must substitute a
	// sane value for everything that texture supplied - not leave the multiply's identity behind.
	// The identity of a multiply is the maximum of the range, which is the worst possible default.
	// Same class of mistake as surfaceMap = 1 below.
	surface.emissiveColor = 0;
#ifndef GG_SUPERQUICK
	surface.emissiveColor = material.GetEmissive();
#if defined(OBJECTSHADER_USE_UVSETS) && !defined(GG_SUPERQUICK)
	[branch]
	if (any(surface.emissiveColor) && material.textures[EMISSIVEMAP].IsValid())
	{
		half4 emissiveMap = material.textures[EMISSIVEMAP].Sample(sampler_objectshader, uvsets);
		surface.emissiveColor *= emissiveMap.rgb * emissiveMap.a;
	}
#endif // OBJECTSHADER_USE_UVSETS && !GG_SUPERQUICK

	surface.emissiveColor *= meshinstance.GetEmissive();
#endif // !GG_SUPERQUICK
#endif // OBJECTSHADER_USE_EMISSIVE

#ifdef GG_PAVEWEAR
	// GG: a room behind the window (#310): lit by the pane's own light, so it follows the lamps' hours and power with them; by
	// day it takes a little of what falls on the window. The glass keeps its reflections
	[branch]
	if (material.IsGGRooms() && GetFrame().gg_rooms_index >= 0)
	{
		const float3 gg_ray = normalize(GetCamera().frustum_corners.screen_to_farplane(ScreenCoord) - GetCamera().position);
		// (the eye's own distance: dist is from the near plane)
		GGRoom gg_in = gg_room(GetMesh().gg_vb_rooms, uvsets.z, surface.P, abs(dot(GetCamera().position - surface.P, surface.facenormal)),
			surface.facenormal, gg_ray, meshinstance.transformRaw.GetMatrix(), uvsets.xy, -0.5);
		gg_in.blend *= saturate(surface.baseColor.a); // a frame or a curtain painted on the glass stays
		// (where the ray leaves by another window of the room: what is outside it, by its own light, #334)
		surface.baseColor.rgb = lerp(surface.baseColor.rgb, lerp(surface.baseColor.rgb * 0.25, gg_in.colour * gg_in.day * (1 - gg_in.glass), 0.8) * GetFrame().gg_rooms_day, gg_in.blend);
		surface.emissiveColor = lerp(surface.emissiveColor, lerp(surface.emissiveColor * gg_in.colour * gg_in.light * GetFrame().gg_rooms_light, gg_in.outside, gg_in.glass), gg_in.blend);
	}
#endif // GG_PAVEWEAR

#ifndef PREPASS
	// GGMAX 1.62b tangent-vis: surface-map / emissive contributors
	[branch]
	switch (GetFrame().gg_debugvis)
	{
	case 10: return float4(surfaceMap.rgb, 1);                    // ORM texture sample (occ/rough/metal)
	case 15: return float4(surface.emissiveColor, 1);             // emissive
	default: break;
	}
#endif // PREPASS

#ifdef OBJECTSHADER_USE_UVSETS
#if defined(TERRAINBLENDED) && !defined(PREPASS)
	// GG: the terrain's own look over the model's foot (its surface and normal below, once the model's own are done)
	GGGround gg_ground = (GGGround)0;
	const float3 gg_ground_dx = ddx(surface.P), gg_ground_dy = ddy(surface.P);
	[branch]
	if (material.GetTerrainBlendRcp() > 0)
	{
		gg_ground = gg_terrain_ground(surface.P, surface.N, gg_ground_dx, gg_ground_dy, material.GetTerrainBlendRcp(), sampler_objectshader);
		surface.baseColor.rgb = lerp(surface.baseColor.rgb, gg_ground.baseColor.rgb, gg_ground.blend);
		surface.emissiveColor = lerp(surface.emissiveColor, gg_ground.emissive, gg_ground.blend);
	}
#endif // TERRAINBLENDED && !PREPASS
#endif // OBJECTSHADER_USE_UVSETS

	[branch]
	if (!material.IsUsingSpecularGlossinessWorkflow())
	{
		// Premultiply these before evaluating decals:
		surfaceMap.g *= material.GetRoughness();
		surfaceMap.b *= material.GetMetalness();
		surfaceMap.a *= material.GetReflectance();
	}

#if defined(TERRAINBLENDED) && !defined(PREPASS) && defined(OBJECTSHADER_USE_UVSETS)
	surfaceMap = lerp(surfaceMap, gg_ground.surfaceMap, gg_ground.blend);
#endif // TERRAINBLENDED && !PREPASS && OBJECTSHADER_USE_UVSETS

#ifdef TILEDFORWARD
	const uint flat_tile_index = GetFlatTileIndex(pixel);
#endif // TILEDFORWARD

#ifndef PREPASS
#ifndef WATER
#ifdef FORWARD
	ForwardDecals(surface, surfaceMap, sampler_objectshader_clamp);
#endif // FORWARD

#if defined(TILEDFORWARD) && !defined(GG_SUPERQUICK)
	// GGMAX 3.34: decals walk the tile's decal list and sample the decal atlas per pixel.
	TiledDecals(surface, flat_tile_index, surfaceMap, sampler_objectshader_clamp);
#endif // TILEDFORWARD && !GG_SUPERQUICK
#endif // WATER
#endif // PREPASS


#ifndef WATER
#ifdef OBJECTSHADER_USE_TANGENT
	[branch]
	if (any(surface.bumpColor))
	{
		// GGMAX 1.63: DX11-parity normal strength. Old engine: N = normalize(lerp(N, bumped,
		// strength)) on the UNSCALED sample, then bumpColor *= strength for downstream users
		// (planar reflection UV shift, refraction) — the response saturates gracefully above 1.
		// New-engine rg pre-scale made strength 4 boil under animation. Water path (below)
		// already uses this exact lerp pattern.
		surface.N = normalize(lerp(surface.N, mul(surface.bumpColor, TBN), material.GetNormalMapStrength()));
		surface.bumpColor.rg *= material.GetNormalMapStrength();
	}
#if defined(TERRAINBLENDED) && !defined(PREPASS) && defined(OBJECTSHADER_USE_UVSETS)
	[branch]
	if (gg_ground.blend > 0)
		surface.N = normalize(lerp(surface.N, gg_ground.N, gg_ground.blend));
#endif // TERRAINBLENDED && !PREPASS && OBJECTSHADER_USE_UVSETS
#ifndef PREPASS
	// GGMAX 1.62 tangent-vis (continued): post-bump modes
	[branch]
	switch (GetFrame().gg_debugvis)
	{
	case 3: return float4(surface.N * 0.5 + 0.5, 1);                                    // final bumped normal
	case 5: return float4(surface.bumpColor.rg * 0.5 + 0.5, 0, 1);                      // strength-scaled map sample
#ifdef OBJECTSHADER_USE_UVSETS
	case 21: // RAW normal-map texel data, no scale/expand (content-churn detector)
		if (material.textures[NORMALMAP].IsValid())
			return float4(material.textures[NORMALMAP].Sample(sampler_objectshader, uvsets).rg, 0, 1);
		return float4(1, 0, 1, 1);
	case 22: // RAW normal-map, forced mip 0 point-of-truth (kills aniso/mip footprint variation)
		if (material.textures[NORMALMAP].IsValid())
		{
			float2 gg_nuv = material.textures[NORMALMAP].GetUVSet() == 0 ? uvsets.xy : uvsets.zw;
			return float4(bindless_textures_half4[descriptor_index(material.textures[NORMALMAP].texture_descriptor)].SampleLevel(sampler_linear_wrap, gg_nuv, 0).rg, 0, 1);
		}
		return float4(1, 0, 1, 1);
#endif
	default: break;
	}
#endif // PREPASS
#endif // OBJECTSHADER_USE_TANGENT
#endif // WATER

#if defined(TILEDFORWARD) && !defined(GG_SUPERQUICK) && !defined(PREPASS) && !defined(WATER)
	// GG: GameGuru's decals' normal maps (TiledDecals, in the world), laid over the surface's normal and its own bump
	[branch]
	if (gg_decal_normal.a > 0)
		surface.N = normalize(surface.N * (1 - gg_decal_normal.a) + gg_decal_normal.rgb);
#endif // TILEDFORWARD && !GG_SUPERQUICK && !PREPASS && !WATER


	half4 specularMap = 1;

#if defined(OBJECTSHADER_USE_UVSETS) && !defined(GG_SUPERQUICK) // GGMAX 3.34
	[branch]
	if (material.textures[SPECULARMAP].IsValid())
	{
		specularMap = material.textures[SPECULARMAP].Sample(sampler_objectshader, uvsets);
	}
#endif // OBJECTSHADER_USE_UVSETS && !GG_SUPERQUICK


#ifdef GG_SUPERQUICK
	// ★★★ GGMAX 3.35f: substitute for the ORM texture instead of leaving the multiply identity.
	//
	// This fixes a defect SHIPPED IN 3.34, and it is the SECOND instance of the same mistake in one
	// change (the first was emissive, 3.35c above). The rungs skip the ORM fetch, which left
	// surfaceMap at 1 - and 1 is not a neutral value here, it is the MAXIMUM of every channel:
	//
	//     roughness   = surfaceMap.g -> the material constant, Wicked's default 0.2, glossy
	//     metalness   = surfaceMap.b -> the material constant
	//     reflectance = surfaceMap.a -> the material constant
	//     albedo      = baseColor * (1 - max(reflectance, metalness))
	//
	// GameGuru content leaves those constants at 1 and lets the ORM map supply the real per-texel
	// value, so max(reflectance, metalness) came out at 1 and ALBEDO WENT TO ZERO. Interiors, which
	// are lit almost entirely by indirect diffuse and so have nothing but albedo to show, rendered
	// BLACK. Outdoors it was less obvious because the content there happens to use lower constants.
	//
	// ★ Found with debugvis 23, added for this hunt: indirect diffuse was IDENTICAL between stock
	// and the rung, which left only albedo, F and occlusion, and no way to look at the first two.
	// Three theories reached by reading the code - metalness, then roughness, then lightmaps - were
	// all wrong. One channel view was right.
	//
	// The substituted values describe a plain matte dielectric: fully rough, no metal, no
	// reflectance, no occlusion darkening. f0 then falls out at 0, so there is no specular lobe and
	// no environment reflection to sample - which is both correct for "no shine detail" and the
	// cheapest thing the BRDF can do.
	//
	// ⚠ THE RULE, paid for twice tonight: when a fast path drops a texture, substitute a sane value
	// for everything that texture supplied. Never leave the multiply's identity behind - for a
	// modulation map the identity is the top of the range, which is the worst possible default.
	surfaceMap = half4(1, 1, 0, 0);
	specularMap = 1;
#endif // GG_SUPERQUICK

	// GGMAX: GameGuru's Steep Rock on the terrain's chunks (ggTerrainRockHF.hlsli): a texture laid on steep slopes from
	// the sides, over the base colour, surface map and normal the virtual texture gave, before the surface is made
#if defined(OBJECTSHADER_USE_NORMAL) && !defined(PREPASS) && !defined(GG_SUPERQUICK)
	{
		const float3 gg_dPdx = ddx(surface.P);
		const float3 gg_dPdy = ddy(surface.P);
		[branch]
		if (GetScene().terrain.gg_rock_strength > 0 && material.IsGGTerrain())
			gg_terrain_rock(GetScene().terrain, sampler_objectshader, surface.P, input.nor, gg_dPdx, gg_dPdy, surface.N, surface.baseColor, surfaceMap);
	}
#endif // OBJECTSHADER_USE_NORMAL && !PREPASS && !GG_SUPERQUICK

	surface.create(material, surface.baseColor, surfaceMap, specularMap);

	// GGMAX 3.35f: the roughness override that used to sit here is gone - surfaceMap.g = 1 above
	// does the same job in the one place that now owns every ORM substitution.
	
	

#ifdef OBJECTSHADER_USE_COMMON
	half wet = input.ao_wet.y;
	if(wet > 0)
	{
		surface.albedo = lerp(surface.albedo, 0, wet);
		surface.roughness = clamp(surface.roughness * sqr(1 - wet), 0.01, 1);
		surface.N = normalize(lerp(surface.N, input.nor, wet));
	}
#endif // OBJECTSHADER_USE_COMMON

	float gg_pressed = 0;	// #320: a track or a footprint in the ground here, its soil fresh and a little darker
#if defined(OBJECTSHADER_USE_NORMAL) && !defined(PREPASS) && !defined(GG_SUPERQUICK)
	[branch]
	if (GetFrame().gg_tracks_index >= 0 && material.IsGGTerrain())
	{
		gg_pressed = gg_ground_tracks(surface.P, dist, surface.N);
		// bruised and the earth showing through wherever it was pressed at all, a shallow dry track too, then darker the deeper
		const half gg_scuff = (half)smoothstep(0.01, 0.13, gg_pressed);
		const half gg_earth = dot(surface.albedo, half3(0.2126, 0.7152, 0.0722));
		surface.albedo = lerp(surface.albedo, gg_earth * half3(0.9, 0.68, 0.46), 0.75 * gg_scuff);
		surface.albedo *= (1 - 0.16 * gg_scuff) * (1 - 0.25 * gg_pressed * (gg_pressed > 0 ? 1 : 0.4));
		surface.occlusion *= 1 - 0.35 * saturate(gg_pressed);
		// #343: rubber on a road, darker and a little smoother than it
		const half gg_rubber = (half)gg_ground_rubber(surface.P);
		surface.albedo *= 1 - 0.55 * gg_rubber;
		surface.roughness = lerp(surface.roughness, min(surface.roughness, 0.62), 0.6 * gg_rubber);
	}
	else if (GetFrame().gg_rubber_index >= 0 && material.IsGGPave())
	{
		// and on a pavement or a fill, which stand over that ground
		const half gg_rubber = (half)gg_ground_rubber(surface.P);
		surface.albedo *= 1 - 0.55 * gg_rubber;
		surface.roughness = lerp(surface.roughness, min(surface.roughness, 0.62), 0.6 * gg_rubber);
	}
#endif // OBJECTSHADER_USE_NORMAL && !PREPASS && !GG_SUPERQUICK

	// GGMAX: GameGuru's wet ground (SetTerrainWetness) on the terrain's chunks, as its DX11 terrain did: by the paint map's
	// value (the four nearest cells blended), each painted texture glossier and darker by its own amounts (the table in
	// gg_wet_buffer) and its bumps smoothed as water fills them; dry inside the dry boxes. Only where the colour is lit (not
	// the depth prepass). With the coat on (#286, the clear coat permutation) the water goes in the coat instead, below
	float2 gg_wetcoat = 0;
	float gg_puddle = 0;	// #257: standing water here (0 none), its normal with the rain's rings
	float gg_damp = 0;	// #257: the damp ring round a puddle
	float3 gg_puddleN = 0;
	float gg_ringW = 0;	// #298: a rain ring's weight here (0 none), its normal gg_ringN
	float3 gg_ringN = 0;
#if defined(OBJECTSHADER_USE_NORMAL) && !defined(PREPASS)
	[branch]
	if ((GetScene().terrain.gg_wetness > 0 || GetFrame().gg_wet_patch_count > 0) && material.IsGGTerrain())
	{
		const ShaderTerrain gg_t = GetScene().terrain;
		const float2 gg_wetresp = GGTerrainWetResponse(surface.P);
		[branch]
		if (any(gg_wetresp > 0))
		{
			gg_puddle = GGTerrainPuddle(surface.P, input.nor, gg_wetresp.x, gg_damp);
			// #320: water stands in the deep of a rut while the ground is soaked
			gg_puddle = max(gg_puddle, 0.8 * smoothstep(0.5, 0.85, gg_pressed) * saturate(gg_t.gg_wetness * 2.5 - 1.5));
			[branch]
			if (gg_puddle > 0)
				gg_puddleN = GGTerrainPuddleNormal(surface.P, input.nor, GetFrame().time);
			// water standing in a wet patch (SetWetPatch), as a puddle
			float3 gg_poolN;
			const float gg_pool = GGWetPatchPool(surface.P, input.nor, gg_wetresp.x, GetFrame().time, gg_poolN);
			[branch]
			if (gg_pool > gg_puddle)
			{
				gg_puddle = gg_pool;
				gg_puddleN = gg_poolN;
				gg_damp = 0;
			}
			// #298: the rain's rings on the wet ground outside the puddles, as the puddles' (none under cover)
			[branch]
			if (GetFrame().gg_rain_rings.x > 0 && gg_puddle < 1)
			{
				const float gg_k = GetFrame().gg_rain_rings.x * gg_wetresp.x * (1 - GGRainCovered(surface.P));
				[branch]
				if (gg_k > 0)
				{
					gg_ringN = GGRainRingNormal(surface.P, input.nor, GetFrame().time, gg_k, GetFrame().gg_rain_rings.z, gg_ringW);
					gg_ringW *= 1 - gg_puddle;
				}
			}
#ifdef CLEARCOAT
			[branch]
			if (gg_t.gg_wet_coat > 0)
			{
				// a coat of water (#286): the ground keeps its own roughness and bumps under it, a little smoother where the
				// water fills its pores, darker by its own amount; the coat is set after the material's own, below
				gg_wetcoat = gg_wetresp;
				surface.roughness = lerp(surface.roughness, surface.roughness * 0.7, gg_wetresp.x);
				surface.N = normalize(lerp(surface.N, normalize(input.nor), 0.8 * gg_puddle));	// #257: a puddle's water fills the ground's bumps
			}
			else
#endif // CLEARCOAT
			{
				// the water film glossy but not a mirror (gg_puddle_look.y its least roughness), the ground's bumps kept under it
				// by gg_puddle_look.x: a wet road's reflections blurred and broken, the puddles alone sharp
				surface.roughness = lerp(surface.roughness, max(0.05, gg_t.gg_puddle_look.y), gg_wetresp.x);
				surface.N = normalize(lerp(surface.N, normalize(input.nor), gg_wetresp.x * 0.5 * (1 - gg_t.gg_puddle_look.x)));
				// #257: a puddle a near mirror, its rings in the normal
				[branch]
				if (gg_puddle > 0)
				{
					surface.roughness = lerp(surface.roughness, 0.02, gg_puddle);
					surface.N = normalize(lerp(surface.N, gg_puddleN, gg_puddle));
				}
				// #298: a ring a thin film of water on the wet ground, smoother than round it
				[branch]
				if (gg_ringW > 0)
				{
					surface.roughness = lerp(surface.roughness, 0.05, 0.8 * gg_ringW);
					surface.N = normalize(lerp(surface.N, gg_ringN, gg_ringW));
				}
			}
			surface.albedo *= 1 - gg_wetresp.y;
			surface.albedo *= 1 - gg_t.gg_puddle_look.z * gg_puddle;	// #257: the water's depth darkens the ground under it
			// the damp ring round a puddle: darker and smoother than the wet road round it
			surface.albedo *= 1 - 0.2 * gg_damp;
			surface.roughness = lerp(surface.roughness, surface.roughness * 0.6, gg_damp);
		}
	}
	// #298: the tops open to the rain (a roof, a pavement): facing up and lying on the highest surface the sky map holds there,
	// while the ground is wet, take the rain by their own roughness (GGRainTopRoughness: darker, glossier, its bumps half
	// filled) and the rain's rings in it, a ring a thinner film still, smoother than round it. Water spilt on them
	// (SetWetPatch) the same without the rings, whatever is over them
	[branch]
	if (((GetFrame().gg_rain_rings.y > 0 && GetScene().terrain.gg_wetness > 0) || GetFrame().gg_wet_patch_count > 0) && !material.IsGGTerrain() && input.nor.y > 0.8 && !material.IsWeaponShadow())
	{
		const float gg_open = GGRainTopFilm(surface.P, input.nor);
		const GGWetSpill gg_spill = GGWetPatchTop(surface.P, input.nor);
		const float gg_film = max(gg_open * saturate(GetFrame().gg_rain_rings.y), gg_spill.wet);
		[branch]
		if (gg_film > 0)
		{
			float gg_dark;
			const float gg_wetrough = GGRainTopRoughness(surface.roughness, gg_dark);
			surface.albedo *= 1 - min(gg_dark * GGWetPatchDark(gg_spill.wet), 0.6) * gg_film;
			surface.roughness = lerp(surface.roughness, gg_wetrough, 0.85 * gg_film);
			// the sky map's reflection dimmed as the road's water coat has it (darker at night, gg_wet_coat_sky); not a metal's,
			// whose reflection is all its colour
			if (GetFrame().gg_rain_rings.w > 0)
				surface.gg_env_sky = lerp(1, GetScene().terrain.gg_wet_coat_sky, gg_film * (1 - saturate((max3(surface.f0) - 0.08) * 5)));
			surface.N = normalize(lerp(surface.N, normalize(input.nor), gg_film * 0.5 * (1 - GetScene().terrain.gg_puddle_look.x)));
			[branch]
			if (gg_open > 0)
			{
				gg_ringN = GGRainRingNormal(surface.P, input.nor, GetFrame().time, GetFrame().gg_rain_rings.y * gg_open, GetFrame().gg_rain_rings.z, gg_ringW);
				surface.roughness = lerp(surface.roughness, 0.05, 0.8 * gg_ringW);
				surface.N = normalize(lerp(surface.N, gg_ringN, gg_ringW));
			}
			// water standing in a wet patch: a near mirror over the darkened stone, the drops still falling in its normal
			[branch]
			if (gg_spill.pool > 0)
			{
				float3 gg_poolN = normalize(input.nor);
				[branch]
				if (gg_spill.drops > 0)
				{
					float gg_dropW;
					gg_poolN = GGRainRingNormal(surface.P, input.nor, GetFrame().time, gg_spill.drops, 1, gg_dropW);
				}
				surface.albedo *= 1 - GetScene().terrain.gg_puddle_look.z * gg_spill.pool;
				surface.roughness = lerp(surface.roughness, 0.02, gg_spill.pool);
				surface.N = normalize(lerp(surface.N, gg_poolN, gg_spill.pool));
			}
		}
	}
#endif // OBJECTSHADER_USE_NORMAL && !PREPASS


#if defined(OBJECTSHADER_USE_UVSETS) && !defined(GG_SUPERQUICK) // GGMAX 3.34
	// Secondary occlusion map:
	[branch]
	if (material.IsOcclusionEnabled_Secondary() && material.textures[OCCLUSIONMAP].IsValid())
	{
		surface.occlusion *= material.textures[OCCLUSIONMAP].Sample(sampler_objectshader, uvsets).r;
	}
#endif // OBJECTSHADER_USE_UVSETS && !GG_SUPERQUICK


#if !defined(PREPASS) && !defined(ENVMAPRENDERING) && !defined(TRANSPARENT) && !defined(CARTOON) && !defined(GG_SUPERQUICK)
	// GGMAX 3.34: SSAO lookup. The MSAO pass itself still runs and still costs its own row in the
	// profiler - Super Quick only stops the object shader reading the result.
	half ggSkySeen = 1;
	[branch]
	if (camera.texture_ao_index >= 0)
	{
		ggSkySeen = bindless_textures_half4[descriptor_index(camera.texture_ao_index)].SampleLevel(sampler_linear_clamp, ScreenCoord, 0).r;
#ifndef WATER
		// GG (#342): the AO and the sky's share are made from the depth, each triangle its own flat way, so a garment swinging in a narrow
		// street had whole triangles black beside lit ones. Its share is taken from the cloth 6 units round, the lighter parts first (cloth
		// is thin: the light on its other side comes through)
		[branch]
		if (gg_is_garment(material) && camera.texture_lineardepth_index >= 0)
		{
			Texture2D<float> ggDepth = bindless_textures_float[descriptor_index(camera.texture_lineardepth_index)];
			const float ggAt = ggDepth.SampleLevel(sampler_point_clamp, ScreenCoord, 0) * camera.z_far;
			const float ggReach = 6.0 * camera.projection[1][1] * 0.5 / max(ggAt, 1);
			const float2 ggRound = float2(ggReach * camera.internal_resolution.y * camera.internal_resolution_rcp.x, ggReach);
			float ggSum = 0, ggWeights = 0;
			[unroll]
			for (uint ggTap = 0; ggTap < 16; ++ggTap)
			{
				float2 ggWay;
				sincos(ggTap * 2.39996, ggWay.y, ggWay.x);
				const float2 ggUV = ScreenCoord + ggWay * sqrt((ggTap + 0.5) / 16.0) * ggRound;
				const float ggSeen = bindless_textures_half4[descriptor_index(camera.texture_ao_index)].SampleLevel(sampler_linear_clamp, ggUV, 0).r;
				const float ggNear = saturate(1.5 - abs(ggDepth.SampleLevel(sampler_point_clamp, ggUV, 0) * camera.z_far - ggAt) / 8.0);
				const float ggWeight = ggNear * (0.01 + ggSeen * ggSeen * ggSeen);
				ggSum += ggSeen * ggWeight;
				ggWeights += ggWeight;
			}
			ggSkySeen = max(ggSkySeen, half(ggSum / max(ggWeights, 1e-5)));
		}
#endif // WATER
	}
#ifndef WATER
	// GG: SSGI's alpha is the share of the sky its neighbours on screen leave seen (1 unless gg_ssgi_count_once, #285): the
	// sky's light darkened once, by the AO or SSGI's own, whichever hides more, where SSGI's bounce stands in for it
	[branch]
	if (camera.texture_ssgi_index >= 0)
	{
		ggSkySeen = min(ggSkySeen, bindless_textures_half4[descriptor_index(camera.texture_ssgi_index)].SampleLevel(sampler_linear_clamp, ScreenCoord, 0).a);
	}
#endif // WATER
	surface.occlusion *= ggSkySeen;
#endif // !PREPASS && !ENVMAPRENDERING && !TRANSPARENT && !CARTOON && !GG_SUPERQUICK

#if defined(TRANSPARENT) && !defined(PREPASS) && !defined(ENVMAPRENDERING)
	// GG: the gun in hand is drawn in the transparent pass, which reads no AO: its sky and probe light take the share of the sky
	// seen where the camera stands instead (#284's map, gg_weapon_skyvis), so under a bridge deck at night it darkens as the
	// deck does (the user's run 2671)
	[branch]
	if (GetFrame().gg_weapon_skyvis_index >= 0 && material.IsWeaponShadow())
	{
		surface.occlusion *= bindless_textures_float[descriptor_index(GetFrame().gg_weapon_skyvis_index)][uint2(0, 0)];
	}
#endif // TRANSPARENT && !PREPASS && !ENVMAPRENDERING

#ifndef PREPASS
	// GGMAX 1.62b tangent-vis: derived surface parameters (post surface.create)
	[branch]
	switch (GetFrame().gg_debugvis)
	{
	case 11: return float4(surface.roughness.xxx, 1);             // final roughness
	case 12: return float4(surface.f0, 1);                        // specular F0
	case 13: return float4(surface.occlusion.xxx, 1);             // occlusion (vertex AO x map x SSAO)
	default: break;
	}
#endif // PREPASS


#ifdef ANISOTROPIC
	surface.aniso.strength = material.GetAnisotropy();
	surface.aniso.direction = half2(material.GetAnisotropyCos(), material.GetAnisotropySin());

#ifdef OBJECTSHADER_USE_UVSETS
	[branch]
	if (material.textures[ANISOTROPYMAP].IsValid())
	{
		half2 anisotropyTexture = material.textures[ANISOTROPYMAP].Sample(sampler_objectshader, uvsets).rg * 2 - 1;
		surface.aniso.strength *= length(anisotropyTexture);
		surface.aniso.direction = mul(half2x2(surface.aniso.direction.x, surface.aniso.direction.y, -surface.aniso.direction.y, surface.aniso.direction.x), normalize(anisotropyTexture));
	}
#endif // OBJECTSHADER_USE_UVSETS

	surface.aniso.T = normalize(mul(TBN, half3(surface.aniso.direction, 0)));

#endif // ANISOTROPIC


#ifdef SHEEN
	surface.sheen.color = material.GetSheenColor();
	surface.sheen.roughness = material.GetSheenRoughness();

#ifdef OBJECTSHADER_USE_UVSETS
	[branch]
	if (material.textures[SHEENCOLORMAP].IsValid())
	{
		surface.sheen.color = material.textures[SHEENCOLORMAP].Sample(sampler_objectshader, uvsets).rgb;
	}
	[branch]
	if (material.textures[SHEENROUGHNESSMAP].IsValid())
	{
		surface.sheen.roughness = material.textures[SHEENROUGHNESSMAP].Sample(sampler_objectshader, uvsets).a;
	}
#endif // OBJECTSHADER_USE_UVSETS
#endif // SHEEN


#ifdef CLEARCOAT
	surface.clearcoat.factor = material.GetClearcoat();
	surface.clearcoat.roughness = material.GetClearcoatRoughness();
	surface.clearcoat.N = input.nor;

#ifdef OBJECTSHADER_USE_UVSETS
	[branch]
	if (material.textures[CLEARCOATMAP].IsValid())
	{
		surface.clearcoat.factor = material.textures[CLEARCOATMAP].Sample(sampler_objectshader, uvsets).r;
	}
	[branch]
	if (material.textures[CLEARCOATROUGHNESSMAP].IsValid())
	{
		surface.clearcoat.roughness = material.textures[CLEARCOATROUGHNESSMAP].Sample(sampler_objectshader, uvsets).g;
	}
#ifdef OBJECTSHADER_USE_TANGENT
	[branch]
	if (material.textures[CLEARCOATNORMALMAP].IsValid())
	{
		half3 clearcoatNormalMap = half3(material.textures[CLEARCOATNORMALMAP].Sample(sampler_objectshader, uvsets).rg, 1);
		clearcoatNormalMap = clearcoatNormalMap * 2 - 1;
		surface.clearcoat.N = mul(clearcoatNormalMap, TBN);
	}
#endif // OBJECTSHADER_USE_TANGENT

	surface.clearcoat.N = normalize(surface.clearcoat.N);

#endif // OBJECTSHADER_USE_UVSETS
	// GG: GameGuru's wet ground as a coat of water (#286): as glossy as the painted texture's wet gloss, flat as water lies
	// (the ground's own geometric normal), its roughness the coat's (SetTerrainWetCoat)
	[branch]
	if (gg_wetcoat.x > 0)
	{
		surface.clearcoat.factor = gg_wetcoat.x;
		// the film over a wet road (#257): at least gg_puddle_look.y rough and keeping gg_puddle_look.x of the ground's bumps,
		// so its reflections blur and break up; a puddle's water a flat mirror (below)
		surface.clearcoat.roughness = max(GetScene().terrain.gg_wet_coat, GetScene().terrain.gg_puddle_look.y);
		surface.clearcoat.f0 = 0.02;	// water's (an index of 1.33), not lacquer's
		surface.clearcoat.N = normalize(lerp(normalize(input.nor), surface.N, GetScene().terrain.gg_puddle_look.x));
		// #257: a puddle's water full in the coat, a near mirror with the rain's rings
		[branch]
		if (gg_puddle > 0)
		{
			surface.clearcoat.factor = max(surface.clearcoat.factor, gg_puddle);
			surface.clearcoat.roughness = lerp(surface.clearcoat.roughness, 0.02, gg_puddle);
			surface.clearcoat.N = normalize(lerp(surface.clearcoat.N, gg_puddleN, gg_puddle));
		}
		// #298: a rain ring in the coat outside the puddles
		[branch]
		if (gg_ringW > 0)
		{
			surface.clearcoat.roughness = lerp(surface.clearcoat.roughness, 0.05, 0.8 * gg_ringW);
			surface.clearcoat.N = normalize(lerp(surface.clearcoat.N, gg_ringN, gg_ringW));
		}
		surface.clearcoat_gg_sky = GetScene().terrain.gg_wet_coat_sky;
		surface.clearcoat_gg_cap = 8; // a lamp's highlight on the water bright but not past what the bloom can take
	}
#endif // CLEARCOAT

	surface.sss = material.GetSSS();
	surface.sss_inv = material.GetSSSInverse();

#ifdef WATER
	surface.extinction = material.GetSheenColor().rgb; // Note: sheen color is repurposed as extinction color for water
#endif // WATER

	surface.pixel = pixel;
	surface.screenUV = ScreenCoord;

#if !defined(PREPASS) && !defined(WATER)
	// GG: geometric specular anti-aliasing (Tokuyoshi and Kaplanyan 2019, #275): the normal's change across the screen widens
	// the highlight, so a thin or far glossy surface (a rotor blade) no longer sparkles as it moves under the pixels; strength in
	// gg_fog_height_extra.w, 0 off (the branch is uniform, so the derivatives inside it are sound)
	[branch]
	if (GetFrame().gg_fog_height_extra.w > 0)
	{
		const float3 gg_dndx = ddx(surface.N);
		const float3 gg_dndy = ddy(surface.N);
		const float gg_var = 0.25 * GetFrame().gg_fog_height_extra.w * (dot(gg_dndx, gg_dndx) + dot(gg_dndy, gg_dndy));
		const float gg_r = surface.roughness;
		surface.roughness = (half)sqrt(sqrt(saturate(gg_r * gg_r * gg_r * gg_r + min(2 * gg_var, 0.18))));
	}
#endif

	surface.update();

#ifndef PREPASS
	// ★ GGMAX 3.35e: the two DERIVED terms ApplyLighting multiplies everything by. Everything
	// else in this debug set is either an input to surface.create or an output of the light
	// loops; albedo and F sit between the two and were invisible. Added while chasing an
	// interior that went black on a Super Quick rung with an identical indirect-diffuse channel,
	// which narrowed the cause to exactly these two and left no way to look at either.
	[branch]
	switch (GetFrame().gg_debugvis)
	{
	case 23: return float4(surface.albedo, 1);   // baseColor * (1 - max(reflectance, metalness))
	case 24: return float4(surface.F, 1);        // EnvBRDFApprox - diffuse is scaled by (1 - F)
	default: break;
	}
	// GG: 51, the terrain's chunks textured and unlit (their lighting's cost)
	[branch]
	if (GetFrame().gg_debugvis == 51 && material.IsGGTerrain())
		return float4(surface.albedo, 1);
#endif // PREPASS

	half3 ambient = GetAmbient(surface.N);
	ambient = lerp(ambient, ambient * surface.sss.rgb, saturate(surface.sss.a));

	Lighting lighting;
	lighting.create(0, 0, ambient, 0);

	
	half4 color = surface.baseColor;

#ifdef WATER
	// GG: the plane of this water's own surface, its unbumped normal through the pixel: the depth below it is measured
	// from there, as a river (the spline tool's) runs downhill and isn't at the scene's one reflection plane, the sea's
	// (the ocean sets it); the planar reflection is that plane's, so it is taken only near it, the probes' elsewhere
	const float3 gg_water_N = normalize(surface.N);
	const float4 gg_water_plane = float4(gg_water_N, -dot(gg_water_N, surface.P));
	const half gg_water_planar = (half)saturate(1 - abs(dot(float4(surface.P, 1), camera.reflection_plane)) / 200.0);
	//NORMALMAP
	half2 bumpColor0 = 0;
	half2 bumpColor1 = 0;
	half2 bumpColor2 = 0;
	// GG: a river (the spline tool's; userdata.y is its flow rate, 0 for any other water), as DX11's River Water shader
	// drew it: the normal map flows down the UVs' v at this point's speed (the second UVs' y, 1 the river's base speed),
	// sampled twice half a cycle apart and cross-faded (two-phase flow, so a fast stretch never smears), each cycle
	// starting somewhere new so the reset doesn't pulse, and a larger, slower pair under it breaks the repeat; choppier
	// where it is turbulent (the second UVs' x). The foam pattern is the normal map's alpha
	const float gg_river_flow = asfloat(material.userdata.y);
	half gg_river_turbulence = 0;
	half gg_river_foamtex = 0;
	[branch]
	if (gg_river_flow > 0 && material.textures[NORMALMAP].IsValid())
	{
		Texture2D<half4> texture_normalmap = bindless_textures_half4[descriptor_index(material.textures[NORMALMAP].texture_descriptor)];
		gg_river_turbulence = (half)saturate(uvsets.z);
		const float flowRate = gg_river_flow * max(0.0, uvsets.w); // texture tiles a second
		const float phaseRate = 0.35; // cycles a second
		const float time = GetTime();
		const float phase0 = frac(time * phaseRate);
		const float phase1 = frac(time * phaseRate + 0.5);
		const half weight0 = (half)(1 - abs(2 * phase0 - 1));
		const float travel = flowRate / phaseRate;
		const float2 jump0 = frac(floor(time * phaseRate) * float2(0.3713, 0.6197));
		const float2 jump1 = frac(floor(time * phaseRate + 0.5) * float2(0.5281, 0.2879) + 0.5);
		const float2 uvA = uvsets.xy + jump0 - float2(0, travel * phase0);
		const float2 uvB = uvsets.xy + jump1 - float2(0, travel * phase1);
		const float2 uvC = uvsets.xy * 0.37 + jump0.yx - float2(0, travel * 0.6 * 0.37 * phase0);
		const float2 uvD = uvsets.xy * 0.37 + jump1.yx - float2(0, travel * 0.6 * 0.37 * phase1);
		const half4 sA = texture_normalmap.Sample(sampler_objectshader, uvA);
		const half4 sB = texture_normalmap.Sample(sampler_objectshader, uvB);
		const half4 sC = texture_normalmap.Sample(sampler_objectshader, uvC);
		const half4 sD = texture_normalmap.Sample(sampler_objectshader, uvD);
		const half2 fine = (2 * sA.rg - 1) * weight0 + (2 * sB.rg - 1) * (1 - weight0);
		const half2 broad = (2 * sC.rg - 1) * weight0 + (2 * sD.rg - 1) * (1 - weight0);
		bumpColor0 = lerp(fine, broad, 0.35) * (1 + 1.5 * gg_river_turbulence);
		gg_river_foamtex = lerp(lerp(sB.a, sA.a, weight0), lerp(sD.a, sC.a, weight0), 0.4);
	}
	else if (material.textures[NORMALMAP].IsValid())
	{
		Texture2D<half4> texture_normalmap = bindless_textures_half4[descriptor_index(material.textures[NORMALMAP].texture_descriptor)];
		const float2 UV_normalMap = material.textures[NORMALMAP].GetUVSet() == 0 ? uvsets.xy : uvsets.zw;
		bumpColor0 = 2 * texture_normalmap.Sample(sampler_objectshader, UV_normalMap - material.texMulAdd.ww).rg - 1;
		bumpColor1 = 2 * texture_normalmap.Sample(sampler_objectshader, UV_normalMap + material.texMulAdd.zw).rg - 1;
	}
	[branch]
	if (camera.texture_waterriples_index >= 0)
	{
		bumpColor2 = bindless_textures_half4[descriptor_index(camera.texture_waterriples_index)].SampleLevel(sampler_linear_clamp, ScreenCoord, 0).rg;
	}
	surface.bumpColor = half3(bumpColor0 + bumpColor1 + bumpColor2, 1)  * material.GetRefraction();
	surface.N = normalize(lerp(surface.N, mul(normalize(surface.bumpColor), TBN), material.GetNormalMapStrength()));
	surface.bumpColor.rg *= material.GetNormalMapStrength();

	[branch]
	if (camera.texture_reflection_index >= 0 && gg_water_planar > 0)
	{
		//REFLECTION
		float4 reflectionUV = mul(camera.reflection_view_projection, float4(surface.P, 1));
		reflectionUV.xy /= reflectionUV.w;
		reflectionUV.xy = clipspace_to_uv(reflectionUV.xy) + surface.bumpColor.rg;
		half3 reflectiveColor = bindless_textures_half4[descriptor_index(camera.texture_reflection_index)].SampleLevel(sampler_linear_mirror, reflectionUV.xy, 0).rgb;
		[branch]
		if(camera.texture_reflection_depth_index >= 0)
		{
			// GGMAX 3.90: twin of the oceanSurfacePS.hlsl change - point -> linear on a depth that
			// drives a hard blend. This #ifdef WATER block is DEAD in GG (no SHADERTYPE_WATER),
			// but it is a family member and diverging twins are how this codebase grows bugs.
			float reflectiveDepth = bindless_textures[descriptor_index(camera.texture_reflection_depth_index)].SampleLevel(sampler_linear_clamp, reflectionUV.xy, 0).r;
			float3 reflectivePosition = reconstruct_position(reflectionUV.xy, reflectiveDepth, camera.reflection_inverse_view_projection);
			float4 water_plane = camera.reflection_plane;
			float water_depth = -dot(float4(reflectivePosition, 1), water_plane);
			reflectiveColor.rgb = lerp(color.rgb, reflectiveColor.rgb, saturate(exp(-water_depth * color.a)));
		}
		lighting.indirect.specular += reflectiveColor * surface.F * gg_water_planar;
	}
#endif // WATER



#ifdef TRANSPARENT
	surface.transmission = lerp(material.GetTransmission(), 1, material.GetCloak());
	
	[branch]
	if (surface.transmission > 0)
	{
#ifdef OBJECTSHADER_USE_UVSETS
		[branch]
		if (material.textures[TRANSMISSIONMAP].IsValid())
		{
			half transmissionMap = (half)material.textures[TRANSMISSIONMAP].Sample(sampler_objectshader, uvsets).r;
			surface.transmission *= transmissionMap;
		}
#endif // OBJECTSHADER_USE_UVSETS

		[branch]
		if (camera.texture_refraction_index >= 0)
		{
			Texture2D<half4> texture_refraction = bindless_textures_half4[descriptor_index(camera.texture_refraction_index)];
			float2 size;
			float mipLevels;
			texture_refraction.GetDimensions(0, size.x, size.y, mipLevels);
			const float2 normal2D = mul((float3x3)camera.view, surface.N.xyz).xy;
			float2 perturbatedRefrTexCoords = ScreenCoord.xy + normal2D * lerp(material.GetRefraction(), 0.1, material.GetCloak());
			float mip = lerp(surface.roughness, 0.1, material.GetCloak()) * mipLevels;
			float chromatic = material.GetChromaticAberration() / size;
			half refractiveColorR = texture_refraction.SampleLevel(sampler_linear_clamp, perturbatedRefrTexCoords + float2(1, 1) * chromatic, mip).r;
			half refractiveColorG = texture_refraction.SampleLevel(sampler_linear_clamp, perturbatedRefrTexCoords + float2(0, 0) * chromatic, mip).g;
			half refractiveColorB = texture_refraction.SampleLevel(sampler_linear_clamp, perturbatedRefrTexCoords - float2(1, 1) * chromatic, mip).b;
			half3 refractiveColor = half3(refractiveColorR, refractiveColorG, refractiveColorB);
			surface.refraction.rgb = lerp(surface.albedo, 1, material.GetCloak()) * refractiveColor.rgb;
			surface.refraction.a = surface.transmission;
		}
	}
#endif // TRANSPARENT


#if defined(OBJECTSHADER_USE_COMMON) && !defined(GG_SUPERQUICK) // GGMAX 3.34
	LightMapping(meshinstance.lightmap, input.atl, lighting, surface);
#endif // OBJECTSHADER_USE_COMMON && !GG_SUPERQUICK


#ifdef PLANARREFLECTION
	lighting.indirect.specular += PlanarReflection(surface, surface.bumpColor.rg) * surface.F;
#endif


#ifdef FORWARD
	ForwardLighting(surface, lighting);
#endif // FORWARD


#ifdef TILEDFORWARD
	TiledLighting(surface, lighting, flat_tile_index);
#endif // TILEDFORWARD


#if !defined(WATER) && !defined(ENVMAPRENDERING) && !defined(TRANSPARENT) && !defined(CARTOON) && !defined(GG_SUPERQUICK)
	// GGMAX 3.34: screen-space reflections and screen-space GI lookups.
	[branch]
	if (camera.texture_ssr_index >= 0)
	{
		half4 ssr = bindless_textures_half4[descriptor_index(camera.texture_ssr_index)].SampleLevel(sampler_linear_clamp, ScreenCoord, 0);
#ifdef CLEARCOAT
		// GG: a coat reflects by its own Fresnel over the base's (#286: SSR traces the coat's normal and roughness)
		lighting.indirect.specular = lerp(lighting.indirect.specular, ssr.rgb * (surface.F * (1 - surface.clearcoat.F) + surface.clearcoat.F), ssr.a);
#else
		lighting.indirect.specular = lerp(lighting.indirect.specular, ssr.rgb * surface.F, ssr.a);
#endif // CLEARCOAT
	}
	[branch]
	if (camera.texture_ssgi_index >= 0)
	{
		surface.ssgi = bindless_textures_half4[descriptor_index(camera.texture_ssgi_index)].SampleLevel(sampler_linear_clamp, ScreenCoord, 0).rgb;
	}
#endif // !WATER && !ENVMAPRENDERING && !TRANSPARENT && !CARTOON && !GG_SUPERQUICK

#ifdef WATER
	[branch]
	if (camera.texture_refraction_index >= 0)
	{
		// Water refraction:
		float4 water_plane = gg_water_plane; // GG: was camera.reflection_plane, the sea's
		const float camera_above_water = dot(float4(camera.position, 1), water_plane) < 0; 
		Texture2D<half4> texture_refraction = bindless_textures_half4[descriptor_index(camera.texture_refraction_index)];
		// First sample using full perturbation:
		float2 refraction_uv = ScreenCoord.xy + surface.bumpColor.rg;
		float refraction_depth = find_max_depth(refraction_uv, 2, 2);
		float3 refraction_position = reconstruct_position(refraction_uv, refraction_depth);
		float water_depth = -dot(float4(refraction_position, 1), water_plane);
		if(camera_above_water)
			water_depth = -water_depth;
		if(water_depth <= 0)
		{
			// Above water, fill holes by taking unperturbed sample:
			refraction_uv = ScreenCoord.xy;
		}
		else
		{
			// Below water, compute perturbation according to first sample water depth:
			refraction_uv = ScreenCoord.xy + surface.bumpColor.rg * saturate(1 - exp(-water_depth));
		}
		surface.refraction.rgb = (half3)texture_refraction.SampleLevel(sampler_linear_mirror, refraction_uv, 0).rgb;
		// Recompute depth params again with actual perturbation:
		refraction_depth = texture_depth.SampleLevel(sampler_point_clamp, refraction_uv, 0);
		refraction_position = reconstruct_position(refraction_uv, refraction_depth);
		water_depth = max(water_depth, -dot(float4(refraction_position, 1), water_plane));
		if(camera_above_water)
			water_depth = -water_depth;
		// Water fog computation:
		float waterfog = saturate(exp(-water_depth * color.a));
		float3 transmittance = saturate(exp(-water_depth * surface.extinction * color.a));
		[branch]
		if (gg_river_flow > 0)
		{
			// GG: a river never clearer than its least fog (userdata.w, 1 - its clarity), and its foam: white water where it
			// is turbulent and along its banks where it is shallow (userdata.z the bank foam), hiding what is beneath
			waterfog = min(waterfog, 1 - saturate(asfloat(material.userdata.w)));
			const half shore = (half)(saturate(1 - water_depth / 40.0) * saturate(asfloat(material.userdata.z)));
			const half foamMask = max(gg_river_turbulence, shore);
			const half riverFoam = saturate((gg_river_foamtex - (1 - foamMask)) * 3.0) * saturate(foamMask * 4.0);
			surface.albedo = lerp(surface.albedo, 0.8, riverFoam);
			waterfog *= 1 - riverFoam;
		}
		surface.refraction.a = waterfog;
		surface.refraction.rgb *= transmittance;
		color.a = 1;
	}
#endif // WATER

#ifndef PREPASS
	// GGMAX 1.62b tangent-vis: lighting channels (Reinhard x/(1+x) so HDR stays readable)
	[branch]
	switch (GetFrame().gg_debugvis)
	{
	case 17: { float3 c = lighting.direct.diffuse;    return float4(c / (1 + c), 1); }  // sun/local diffuse incl shadows
	case 18: { float3 c = lighting.direct.specular;   return float4(c / (1 + c), 1); }  // direct specular
	case 19: { float3 c = lighting.indirect.diffuse;  return float4(c / (1 + c), 1); }  // ambient/GI diffuse
	case 20: { float3 c = lighting.indirect.specular; return float4(c / (1 + c), 1); }  // reflections/probes
	// GGMAX 3.113: the three SUMMANDS of ApplyLighting's final colour, unencoded (linear HDR, the same
	// post-process as a normal frame). The Reinhard views above saturate on a bright sun - 17 read
	// "baked 0.94 of live" for a term that differed by more - so these compare like with like.
	// GGTerrainBakePS.hlsl answers the same three, which is what they were added for.
	case 25: return float4(surface.albedo * lighting.direct.diffuse / PI, 1);                                               // sun/local diffuse share
	case 26: return float4(surface.albedo * lighting.indirect.diffuse * GetGIBoost() * (1 - surface.F) * surface.occlusion, 1); // ambient diffuse share
	case 27: return float4(lighting.direct.specular + lighting.indirect.specular * surface.occlusion, 1);                    // specular share
	default: break;
	}
#endif // PREPASS

	ApplyLighting(surface, lighting, color);


#if defined(OBJECTSHADER_USE_INSTANCEINDEX) && !defined(GG_SUPERQUICK) // GGMAX 3.34: pow() per pixel
	half4 rimHighlight = meshinstance.GetRimHighlight();
	color.rgb += rimHighlight.rgb * pow(1 - surface.NdotV, rimHighlight.w);
#endif // OBJECTSHADER_USE_INSTANCEINDEX && !GG_SUPERQUICK


#ifdef UNLIT
	color = surface.baseColor;
#endif // UNLIT

#ifdef INTERIORMAPPING
	surface.baseColor.rgb += surface.emissiveColor;
	color = surface.baseColor * InteriorMapping(surface.P, surface.N, surface.V, material, meshinstance);
#endif // INTERIORMAPPING


// Transparent objects has been rendered separately from opaque, so let's apply it now.
// Must also be applied before fog since fog is layered over.
#ifdef TRANSPARENT
	ApplyAerialPerspective(ScreenCoord, surface.P, color);
#endif // TRANSPARENT


	ApplyFog(dist, surface.V, color);

#if !defined(PREPASS) && !defined(TRANSPARENT) && !defined(ENVMAPRENDERING)
	// GG: a thin wire drawn wider than it is shows its own share of what it covers
	[branch]
	if ((material.GetOptions() & SHADERMATERIAL_OPTION_BIT_GG_THINWIRE) && !gg_is_cloth(material))
	{
		color.rgb = (half3)gg_thinwire_colour(material, surface.P, ScreenCoord, color.rgb);
	}
#endif // !PREPASS && !TRANSPARENT && !ENVMAPRENDERING

#ifdef TRANSPARENT
	// GG (#263): the froxel fog in front of a transparent surface, which is drawn after the grid's apply pass
	{
		const half4 gg_froxel = GGFroxelAt(surface.P);
		color.rgb = color.rgb * gg_froxel.a + gg_froxel.rgb;
	}
#endif // TRANSPARENT

#ifndef GG_SUPERQUICK
	color.rgb = mul(saturationMatrix(material.GetSaturation()), color.rgb); // GGMAX 3.34: 3x3 mul per pixel
#endif // !GG_SUPERQUICK

	color = saturateMediump(color);

	half alphatest = material.GetAlphaTest() + meshinstance.GetAlphaTest();
#ifdef GG_WEAPON_FRONT
	alphatest = max(alphatest, 0.95); // GG: the first person weapon's front faces in the depth: solid parts alone (wiRenderer.cpp gg_weapon_front_stamp)
#endif // GG_WEAPON_FRONT

	half dithering = 0;
#ifndef DISABLE_ALPHATEST
#ifndef TRANSPARENT
#ifndef ENVMAPRENDERING
#ifdef OBJECTSHADER_USE_DITHERING
	dithering = input.GetDither();
#endif // OBJECTSHADER_USE_DITHERING
#endif // DISABLE_ALPHATEST
#endif // TRANSPARENT
#endif // ENVMAPRENDERING

#ifndef DISABLE_ALPHATEST
#ifndef TRANSPARENT
	// GGMAX: an alpha-tested surface is solid where its alpha passes the cutout, with a one-pixel soft edge, as DX11's
	// clip() was (and as the grass's, hairparticlePS_prepass.hlsl). AlphaToCoverage takes the raw alpha as the MSAA
	// sample mask and dithers it under TAA, ignoring the cutout, so a texture whose smaller mips hold solid areas near
	// the cutout (texconv --keep-coverage) drew half see-through from the distance its mip changed (runway markings)
	const float gg_alpha = color.a;
	const float gg_alpha_width = max(fwidth(gg_alpha), 0.0001);
	half coverage_alpha = color.a;
	half coverage_test = alphatest;
	if (alphatest > 0)
	{
		coverage_alpha = (half)saturate((gg_alpha - (float)alphatest) / gg_alpha_width + 0.5);
		coverage_test = 0.5;
	}
	// GG: a cutout over 1 passes nothing (an .fpe alphaRef 0 hides a slot, as DX11's clip() did); the soft edge above put up to half
	// coverage on it where the alpha varies, so a hidden slot glittered
	if (alphatest > 1)
		coverage_alpha = 0;
	// GG: under TAA a cutout surface is cut plainly each frame, not dithered with blue noise: the camera's jitter already moves
	// the cut every frame for the TAA to average, and the dither on top broke thin markings far off (a zebra crossing's
	// stripes, its alpha mipped near the cutout) into speckles the TAA's neighbourhood clamp kept
	if (alphatest > 0 && dithering <= 0 && (GetFrame().options & OPTION_BIT_TEMPORALAA_ENABLED))
		coverage = coverage_alpha >= 0.5 ? ~0u : 0u;
	else
	coverage = AlphaToCoverage(coverage_alpha, coverage_test, dithering, input.pos); // opaque soft alpha test (MSAA, temporal AA support)
	// GG: a plant's pixels inside a vehicle's box are cut (an .fpe's killboxclip = 1), so its fronds don't poke through a car
	// parked in it; in the depth prepass too, so nothing of it is drawn there
	[branch]
	// (the count's top bit, harness KILLBOX_CLIP debug 1: every alpha-tested pixel in a box is cut, marked or not)
	if (((material.GetOptions() & SHADERMATERIAL_OPTION_BIT_GG_KILLBOXCLIP) || (GetFrame().gg_killbox_clip_count & 0x80000000u))
		&& (GetFrame().gg_killbox_clip_count & 0xFFu) > 0)
	{
#ifdef PREPASS
		// (the depth prepass decides what is drawn: the colour pass draws only where it wrote its depth)
		[branch]
		if (GetMesh().gg_vb_foot >= 0 && (GetFrame().gg_killbox_clip_count & 0x40000000u) == 0)
		{
			const uint gg_vertex = bindless_buffers_uint[descriptor_index(GetMesh().ib)][input.primitiveID * 3];
			const float3 gg_foot = bindless_buffers_float4[descriptor_index(GetMesh().gg_vb_foot)][gg_vertex].xyz;
			if (GGKillBoxClipPiece(mul(meshinstance.transformRaw.GetMatrix(), float4(gg_foot, 1)).xyz, surface.P))
				coverage = 0;
		}
		else
#endif // PREPASS
		if (GGInKillBoxClip(surface.P))
			coverage = 0;
	}
#else
	coverage = AlphaToCoverage(color.a, alphatest, dithering, input.pos); // opaque soft alpha test (MSAA, temporal AA support)
#endif // TRANSPARENT
#endif // DISABLE_ALPHATEST

#ifdef ENVMAPRENDERING
	color = clamp(color, 0, 1000); // don't allow very large values in envmap, because it could cause filtering to blow up
#endif // ENVMAPRENDERING
	
	// end point:
#ifdef PREPASS
#ifndef DEPTHONLY
	PrimitiveID prim;
	prim.init();
	prim.primitiveIndex = input.primitiveID - GetMesh().indexOffset / 3;
	prim.instanceIndex = input.GetInstanceIndex();
	prim.subsetIndex = push.geometryIndex - meshinstance.geometryOffset;
	return prim.pack();
#endif // DEPTHONLY
#else
	return color;
#endif // PREPASS
}


#endif // OBJECTSHADER_COMPILE_PS



#endif // WI_OBJECTSHADER_HF

