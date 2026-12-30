#pragma once
#include "CommonInclude.h"
#include "wiEnums.h"
#include "wiGraphicsDevice.h"
#include "wiScene.h"
#include "wiECS.h"
#include "wiRectPacker.h"
#include "wiPrimitive.h"
#include "wiCanvas.h"
#include "wiMath.h"
#include "shaders/ShaderInterop_Renderer.h"
#include "shaders/ShaderInterop_SurfelGI.h"
#include "wiVector.h"
#include "wiSpinLock.h"
#include "wiAllocator.h"

#include <memory>
#include <limits>

namespace wi
{
	struct VoxelGrid;
	struct PathQuery;
	struct TrailRenderer;
}

namespace wi::renderer
{
	// GGMAX 3.29: discrete steps for distance-driven local shadow resolution. 0 = stock continuous
	// sizing, which re-renders every cached local shadow on every frame the camera translates.
	// Default 4. See the long note at the quantiser in wiRenderer.cpp's Shadowmap packing.
	extern int gg_shadow_res_steps;
	// GGMAX 3.30: 1 = a moving shadow caster refreshes only the lights it is actually near;
	// 0 = stock, where any moving caster re-renders every cached local shadow. See the note at
	// the Phase 2 decision in wiRenderer.cpp.
	extern int gg_shadow_perlight_invalidate;
	// GGMAX 3.30a: frames between forced round-robin refreshes of one cached local shadow. Bounds
	// how long ANY stale shadow can persist, including causes the moved-caster detector misses.
	// 0 disables. Default 4.
	extern int gg_shadow_refresh_floor;
	// GGMAX 3.31: 1 = draw every expensive material permutation (parallax occlusion mapping,
	// planar reflection, anisotropic, clearcoat, cloth, interior mapping) with the base PBR shader
	// and skip tessellation. UNLIT, WATER, CARTOON and TERRAINBLENDED are left alone - see the
	// note at the variant selection in wiRenderer.cpp.
	extern int gg_super_quick_objects;
	// GGMAX BR-0034: 1 = one-tap point light shadows (the Super Quick shadow filter on its own).
	extern int gg_fast_point_shadows;
	// GGMAX 3.89: Water Reflection Size. Width in pixels of the planar reflection render
	// target. 0 = stock, which is GetInternalResolution() / 4 in each axis - 384x200 on a
	// 1536x801 window, confirmed with the harness DUMP_REFLECTION. >0 sets the WIDTH and the
	// height follows the internal resolution's aspect. Read at exactly one site,
	// RenderPath3D::setReflectionsEnabled, so every path that re-creates the reflection
	// targets picks it up for free - including ResizeBuffers and the game's own callers.
	extern int gg_reflection_width;
	extern int gg_reflection_grass;
	extern int gg_reflection_trees;
	extern float gg_reflection_tree_reach;
	// GGMAX: objects whose bounding radius is under this share of their distance from the camera are not drawn in the planar
	// reflection (0 draws them all; SET_REFLDRAW's fourth value)
	extern float gg_reflection_min_size;
	// GGMAX: the SSGI's sampling octaves left out (bit 0 the finest, 2x, to bit 3 the widest, 16x); 0 all drawn
	extern int gg_ssgi_skip;
	// GG: the sky's light darkened once (#285): SSGI also measures the share of each pixel's sky its neighbours on screen
	// block, and the ambient takes the smaller of the AO's and SSGI's visible share in place of the AO's alone; 0 as before
	// (SSGI's bounce added over the sky's full light where it reaches past the AO). The strength scales the blocked share.
	// Changing gg_ssgi_count_once needs the SSGI resources made again (its mips carry the share in their alpha)
	extern int gg_ssgi_count_once;
	extern float gg_ssgi_count_strength;
	// GG: the sky's light held back by the buildings and hills round a point (#284): GameGuru's height map of the level
	// (GG_SkyMap_Set) marched round each pixel after the AO, the AO multiplied by the share of the sky seen. Off by default;
	// strength scales the hidden share, bounce is the share of the hidden sky's light the facades give back, reach in world
	// units, debug 1 writes the share in place of the AO
	extern int gg_skyvis_on;
	// GG: the share of the sky seen at a point, for each lit particle layer's ambient (gg_particle_skyvis, on by default):
	// GameGuru's sky map marched on the CPU at the emitter (GGSkyMap.cpp), 1 where there is no map
	extern float (*gg_particle_skyseen)(float x, float y, float z);
	extern bool gg_particle_skyvis;
	// GG: a NaN or infinite screen-space reflection is written as none (1, the default; 0 as before): one lit the scene
	// past the half float's top and bloomed white
	extern int gg_ssr_nanguard;
	// GG: a mesh's corners placed on screen from the eye (1, the default; 0 as before): through the world's origin their
	// rounding far out changes with the upscaler's sub-pixel shift every frame, and what is near the eye shakes
	extern int gg_eye_relative;
	// GG: a screen-space reflection's hit is judged against the depth cell its ray met, by a tolerance that grows with the
	// distance (1, the default; 0 as before, one pixel within 1.5 units: far hits were kept or lost at random)
	extern int gg_ssr_celltest;
	extern float gg_skyvis_strength;
	extern float gg_skyvis_bounce;
	extern float gg_skyvis_reach;
	// GG: the tree crowns' weight in the sky map (#291): 0 none (the map holds the buildings and hills only), above 0 the map
	// takes a second channel with every standing tree's crown as a disc at its top, and the share of the sky seen is blended
	// that far toward the share past the crowns too (leaves let the rest through); read at the map's build
	extern float gg_skyvis_trees;
	// GG: the gun in hand's sky and probe light darkened by the share of the sky seen where the camera stands (on by default;
	// it follows #284, so nothing changes while the sky visibility is off); drop how far under the eye the point is, in units
	extern bool gg_weapon_skyvis;
	// GG: GameGuru's tree shaders take #284's share of the sky seen, as everything reading the AO does (on by default,
	// harness SET_TREESKYVIS; they read no AO, so without it a tree under a bridge deck keeps the open sky's light)
	extern bool gg_tree_skyvis;
	extern int gg_skyvis_upsample; // GG: 1 the half resolution share taken up by depth, 0 plain bilinear
	extern int gg_skyvis_spread; // GG: 1 a quarter of the directions a frame, averaged over frames, 0 all of them every frame
	extern float gg_weapon_skyvis_drop;
	// GG: the most one point or spot light adds to a surface's diffuse colour, scene units after the albedo, 0 none (Lua
	// SetLocalLightCeiling, the game's end puts it back to 0)
	extern float gg_local_light_ceiling;
	extern float gg_rotorwash_mesh_lean; // GG (#41): the rotor wash's lean on wind materials, world units (0 off)
	extern float gg_rotorwash_mesh_flutter;
	extern int gg_skyvis_debug;
	// GG: the lighting broken down by its sources (#293, harness LIGHT_VIEW): 0 the frame as it is; 1-6 one source alone through the
	// frame's post-process (the sun and lamps, the sky and probes, the same after the AO, SSGI's bounce, the reflections, the glow);
	// 10-16 a source's own texture over the frame (the AO as read, the MSAO alone, #284's sky seen, #285's count, SSGI's bounce,
	// the reflections, where they reflect); 20-25 the sources added one at a time up to the whole
	extern int gg_lightview;
	extern float gg_skyvis_ms; // the last frame's two dispatches as recorded, 0 when not drawn
	extern int gg_ssgi_depth_normals;
	extern bool gg_ssgi_normals_from_depth_now;
	extern bool gg_temporal_upscale;
	extern std::atomic<int> gg_dbg_lod_fading;
	// GGMAX: heat shimmer (see wiRenderer.cpp), drawn by GG_DrawHeatShimmer inside the distortion particles' pass
	extern float gg_heat_strength, gg_heat_start, gg_heat_full, gg_heat_sun_boost, gg_heat_band, gg_heat_scale, gg_heat_speed;
	void GG_DrawHeatShimmer(wi::graphics::CommandList cmd);
	// GGMAX: the sun's light shafts against their stock look, 1 as before: brightness and reach toward the sun (Postprocess_LightShafts)
	extern float gg_lightshaft_gain, gg_lightshaft_length;
	extern int gg_dred_trace_draws;
	void GG_RPTrace(const char* what);
	bool GG_RPTraceNear();
	extern std::string gg_dred_refl_draws;
	extern std::mutex gg_dred_refl_draws_lock;
	// GGMAX: the planar reflection's samples per pixel, 1 (the default: drawn straight into the resolved target, as DX11's
	// reflection is single-sampled) or 4 (stock, resolved after the pass); read where the targets are made
	// (setReflectionsEnabled)
	extern int gg_reflection_samples;
	extern float gg_light_max_distance; // GGMAX: point and spot lights farther than this from the camera (their range added) are left out of the frame; 0 none (the host's SetLightMaxDistance)
	extern bool gg_light_trim; // GG: BR-0006's trim of the visible lights to the entity array (harness SET_LIGHTTRIM)
	extern uint32_t gg_lights_visible; // GGMAX: the lights in view this frame, and how many of them the entity array took (the performance panel)
	extern uint32_t gg_lights_packed;
	extern bool gg_probe_capture; // GGMAX: environment probe captures on or held (wiRenderer.cpp)
	// GGMAX 3.90: Water Reflection Blur. Number of 9-tap separable Gaussian passes run over
	// rtReflection_resolved after the planar reflection pass. 0 = off, image byte-identical.
	// The reflection is magnified ~4x on flat water, so one pass of ~2 texels sigma reads as
	// ~8 screen pixels of even diffusion. Substitutes for resolution: blur and supersampling
	// attack the same under-sampling.
	extern int gg_reflection_blur;
	// GG: 1 draws every object in the planar reflection passes at its last LOD (the level's "Reflections Use
	// Fastest LOD"). Read in DrawScene, which is the one place the reflection's batches are queued.
	extern int gg_reflection_lowest_lod;
	// GG: the DX11 build's apparent size cull (Visibility::gg_min_apparent_area): the main view culls at the level's Apparent
	// Size (gg_main_apparent_area, set each frame by GameGuru), the planar reflection at gg_reflection_apparent_area where
	// that is larger (DX11's "reflections cull more agressively by default", 0.002). gg_apparent_area_cull 0 turns both
	// off, 2 the reflection's only (A/B levers, SET_APPARENTAREA)
	extern int gg_apparent_area_cull;
	extern float gg_main_apparent_area;
	extern float gg_reflection_apparent_area;
	// GG: 1 draws every object's shadow at its last LOD (the level's "Shadows Use Fastest LOD"); 1 draws the environment
	// probes' capture at the last LOD ("Probes Use Fastest LOD"). The DX11 rules, per-category flags in the level's visuals
	extern int gg_shadow_lowest_lod;
	extern int gg_probe_lowest_lod;
	// GG: 0 leaves the transparent objects out of the planar reflection (an A/B lever, SET_REFLTRANSPARENT)
	extern int gg_reflection_transparent;
	// GG: how many object batches the last frame's main and planar reflection passes queued, opaque and transparent
	// (DUMP_LODSTATS)
	extern int gg_dbg_main_opaque_batches;
	extern int gg_dbg_main_transparent_batches;
	extern int gg_dbg_refl_opaque_batches;
	extern int gg_dbg_refl_transparent_batches;
	// GG: set to 1 and the next planar reflection transparent pass lists its objects (instance index, distance), then clears it
	// (DUMP_REFLTRANSP)
	extern int gg_dbg_refl_transparent_capture;
	extern wi::vector<std::pair<uint32_t, float>> gg_dbg_refl_transparent_list;
	// GG: set to 1 and the next planar reflection opaque pass lists the objects gg_reflection_min_size left out (instance
	// index, distance), then clears it (DUMP_REFLSMALL)
	extern int gg_dbg_refl_small_capture;
	extern wi::vector<std::pair<uint32_t, float>> gg_dbg_refl_small_list;
	constexpr wi::graphics::Format format_depthbuffer_main = wi::graphics::Format::D32_FLOAT_S8X24_UINT;
	constexpr wi::graphics::Format format_rendertarget_main = wi::graphics::Format::R11G11B10_FLOAT;
	constexpr wi::graphics::Format format_idbuffer = wi::graphics::Format::R32_UINT;
	constexpr wi::graphics::Format format_rendertarget_shadowmap = wi::graphics::Format::R16G16B16A16_FLOAT;
	// GGMAX 1.58: D32_FLOAT shadow depth (DX11-era fidelity; upstream shipped D16_UNORM).
	// The DX11 fork ran R32_TYPELESS/D32 shadow maps — D16 made every depth margin ~128x
	// coarser at the same bias numbers and quantized away the feathered soft-compare.
	//constexpr wi::graphics::Format format_depthbuffer_shadowmap = wi::graphics::Format::D16_UNORM;
	constexpr wi::graphics::Format format_depthbuffer_shadowmap = wi::graphics::Format::D32_FLOAT;
	constexpr wi::graphics::Format format_rendertarget_envprobe = wi::graphics::Format::R11G11B10_FLOAT;
	constexpr wi::graphics::Format format_depthbuffer_envprobe = wi::graphics::Format::D16_UNORM;

	// GGMAX 1.79: build object PSOs lazily (low-VRAM preset). Must be set BEFORE LoadShaders.
	// See the definition in wiRenderer.cpp for what it trades away.
	extern bool gg_pso_lazy_object;
	// GG: the scene's object pipelines compiled on the loading screen, for every mesh draw pass recorded (wiRenderer.cpp):
	// returns how many were compiled or loaded from the pipeline cache, the time in *pMs; the switch (harness PSO_CACHE
	// scenewarm) and the last run's counts
	int GG_WarmScenePipelines(double* pMs);
	// in play, once a frame on the main thread: the meshes added since (spawned objects) and passes drawn for the first time,
	// their pipelines compiled in the background; and its counts
	void GG_WarmScenePipelinesTick();
	void GG_ScenePipelineWarmTickStats(char* out, int size);
	extern bool gg_scene_pso_warm;
	extern bool gg_scene_pso_warm_dump;
	const char* GG_ScenePipelineWarmStats();

	// GGMAX 2.08: hair/leaf DX11 parity — double-sided transparent geometry does not write depth.
	// Unlike gg_pso_lazy_object this is a SELECTION-time flag: both pipeline permutations are always
	// built, so it can be flipped live (harness SET_HAIRDEPTH) with no shader reload. See the
	// definition in wiRenderer.cpp for the full root cause.
	extern bool gg_transparent_doublesided_nodepthwrite;
	// Draws that took the parity path, cumulative. Proves the rule fired instead of assuming it.
	uint64_t GG_GetNoDepthWriteDrawCount();

	// GGMAX 2.09: first-person weapon depth carve (DX11 BLENDMODE_FORCEDEPTH). Same selection-time
	// nature as the flag above — live-toggleable via the harness SET_WEAPONDEPTH, no reload.
	extern bool gg_weapon_forcedepth;
	// GG: the weapon's visible (front) faces in the depth too, after its back faces' stamp (harness SET_WEAPONDEPTH's second value)
	extern bool gg_weapon_front_stamp;
	// GG: the AO reads a depth without the first person weapon (1, the default; 0 the depth with it, as before): stamped into the
	// prepass, the gun was an occluder to the wall or ground just behind it and darkened a band round its outline. Harness
	// SET_AONOWEAPON. The weapon depth stamps drawn in prepasses since the render path last read them, and the frames whose AO
	// read the depth without the weapon
	extern int gg_ao_noweapon_depth;
	extern int gg_noweapon_passes; // the other passes that read it: 1 the bounced light (SSGI), 2 the sky visibility
	extern std::atomic<uint32_t> gg_weapon_stamps;
	extern std::atomic<uint32_t> gg_ao_noweapon_frames;
	// GGMAX BR-0061: true = skip the first-person weapon set in every pass - the game mirrors its bHideWeapons
	// (Lua SetWeaponArmsVisible) here, as DX11 skipped SHADERTYPE_WEAPON.
	// BR-0061b: the set is GG_WEAPONSHADER (== DX11 shaderType WEAPON), not GG_FORCEDEPTH; see wiRenderer.cpp.
	extern bool gg_hide_weapons;
	// GGMAX BR-0061b: subsets skipped by gg_hide_weapons, cumulative (harness SET_WEAPONDEPTH readout).
	extern std::atomic<uint64_t> gg_dbg_hideweapon_skips;
	// GGMAX 2.10: DX11 product light falloff for punctual lights (energy*(1-d2/r2)^2, no 1/d2);
	// game passes intensity in DX11 energy units (30) when this is on. setup.ini `lightfalloff=0`.
	extern bool gg_dx11_light_falloff;
	// GGMAX 3.114: DX11 fog curve (optical depth past fog start only). setup.ini `fogdx11curve=0`,
	// harness `SET_FOGCURVE 0|1` (fully live).
	extern bool gg_dx11_fog_curve;
	// GG: the height fog also hazes the sky and the volumetric clouds (harness SET_HEIGHTFOG sky 0|1); off by default
	extern bool gg_height_fog_sky;
	// GGMAX 3.126: MSAO blur/upsample depth tolerances behave as if the far plane were this many world
	// units whenever the camera's far plane is larger (0 = stock). setup.ini `msaoreffar`, harness
	// SET_MSAOREFFAR <units>. See Postprocess_MSAO.
	extern float gg_msao_reference_far;
	// GGMAX 3.126b: MSAO depth-pyramid pick at depth edges (0 stock top-left texel, 1 farthest, 2 nearest)
	// and the relative depth range that counts as an edge. setup.ini `msaodownsample`, harness SET_MSAODOWNSAMPLE.
	extern uint32_t gg_msao_downsample_mode;
	extern float gg_msao_downsample_edge;
	// GGMAX 3.129: forward light mask of env probe captures / voxelize (ForwardEntityCullingCPU). true (default) =
	// bit n names slot n of frameCB.lights, the type-sorted array the shader loads; false = stock (bit n =
	// position n in vis.visibleLights, which lights captures with the wrong lights). Harness SET_FWDLIGHTMASK, live.
	extern bool gg_forward_lightmask_slots;
	// GGMAX 3.129: harness DUMP_FWDLIGHTMASK audit. While on, every masked batch checks each set bit against the
	// slot table UpdatePerFrameData recorded this frame (0 by construction for the slots path; it measures the
	// stock mask). [0] = RENDERPASS_ENVMAPCAPTURE, [1] = RENDERPASS_VOXELIZE.
	extern bool gg_forward_lightmask_audit;
	struct GG_ForwardLightMaskAudit
	{
		uint64_t batches = 0;   // masks built
		uint64_t bits = 0;      // bits set
		uint64_t wrong = 0;     // set bits whose slot holds a light that does not touch the batch, or no light
		uint64_t missed = 0;    // lights in slots 0..63 that touch the batch but have no bit
		uint64_t overcap = 0;   // lights in slots 64+ that touch the batch (a 64-bit mask cannot name them)
	};
	void GG_GetForwardLightMaskAudit(GG_ForwardLightMaskAudit out[2], bool reset);
	// Scene light index stored in each frameCB.lights slot of the latest UpdatePerFrameData (first maxCount slots);
	// returns the frame's light slot count.
	uint32_t GG_GetForwardLightSlots(uint32_t* outLightIndices, uint32_t maxCount);
	// GGMAX 2.14: first-person weapon shadow-position pull (DX11 SHADERTYPE_WEAPON parity).
	// setup.ini `weaponshadow=0`, harness `SET_WEAPONSHADOW 0|1` (fully live).
	extern bool gg_weapon_shadow;
	// GGMAX 2.28: directional shadow-caster culling extrusion in WORLD UNITS (inches).
	// Stock Wicked's floor is a metres-scale 1000 units = 25 m, which culled casters whose
	// shadows were still on screen. 0 restores stock. Harness SET_SHADOWEXTRUDE <units>.
	// ⚠ Raising this pulls more casters into the NEAR cascades — measure before trusting it.
	extern float gg_shadow_caster_extrude;
	// GG: the sun's feathered shadow taps nearest the camera (1-8, 8 DX11's); harness SET_SUNSHADOWTAPS
	extern int gg_sun_shadow_taps;
	// GG: the sun's soft shadows by distance from the caster (#292): the penumbra's width per unit of distance between caster
	// and receiver (0 off, the default; the real sun 0.0093) and its cap in shadow atlas texels (1-32, default 8)
	extern int gg_sun_cams_once; // GG: the sun's shadow maps drawn with the matrices the lighting reads them with
	extern bool gg_sun_cams_check; // GG: count the frames whose second working out differed, and by how much
	extern uint32_t gg_sun_cams_frames, gg_sun_cams_apart, gg_sun_cams_midframe;
	extern float gg_sun_cams_worst_depth, gg_sun_cams_worst_texels;
	extern float gg_sun_pcss;
	extern float gg_sun_pcss_cap;
	// GG: geometric specular anti-aliasing's strength in the object shader (#275; 0 off, the default; 1 the paper's)
	extern float gg_spec_aa;
	// GG: rough metals' multi-scatter specular energy (Janos's accaa68f; 0 off, the default, as DX11 drew them; 1 on)
	extern float gg_multiscatter;
	// GG (#298): the rain's rings on wet ground outside the puddles and on tops open to the sky (strengths, 0 off), the share of
	// cells that ring, and how near the sky map's height a top must lie (world units)
	extern float gg_rain_rings_ground;
	extern float gg_rain_rings_tops;
	extern float gg_rain_rings_density;
	extern float gg_rain_rings_margin;
	// GG: the vehicles' boxes a plant's pixels are clipped inside (materials marked MaterialComponent::GG_KILLBOXCLIP): two
	// float4 a box (the centre and the cos of its yaw, then the half sizes and the sin), up to GG_KILLBOX_CLIP_MAX; 0 none
	void SetKillBoxClip(const XMFLOAT4* pShapes, uint32_t count);
	uint32_t GetKillBoxClipCount();
	extern int gg_killbox_clip_pieces; // 1: a plant's pieces hidden from where they meet a box on; 0 only the pixels inside one
	extern int gg_killbox_clip_debug; // 1: every alpha-tested pixel in a box is cut, marked or not (a test lever)
	// GGMAX 2.28: per-frame count of objects the DIRECTIONAL cascade cull selected as casters.
	// The executed-check for gg_shadow_caster_extrude — VISIBLE_OBJECTS cannot see the effect,
	// so without this an A/B cannot distinguish "no cost" from "the knob did nothing".
	extern std::atomic<unsigned int> gg_dbg_shadow_casters;
	// GGMAX BR-0040: per-frame count of sun shadow draws that used the low-resolution slope bias (sun shadow 512/256/128).
	extern std::atomic<unsigned int> gg_dbg_sun_lowres_bias_draws;
	// GGMAX BR-0040: true (default) = the low-res sun slope bias above; false = stock bias at every resolution (A/B only).
	extern bool gg_sun_lowres_bias_enable;
	// GG: sun shadow casters smaller than this many of a cascade's texels left out of it (0 keeps all), and how many
	// object-cascade pairs that left out last frame
	extern float gg_shadow_min_texels;
	extern unsigned int gg_shadow_texel_skipped;
	// GGMAX 2026-12-09: the sun's object-caster slope level, -1 = automatic (BR-0040), 0..3 = -4/-2/-1/-0.5 (testpro2 door leak).
	extern int gg_sun_bias_level_override;
	// GGMAX 2026-12-09: GG's per-level Sun Shadow Bias as an engine level 0..3 (0 = slope -4 = DX11), written every frame by GG.
	extern uint32_t gg_sun_bias_level_user;
	// GGMAX BR-0044: the same for point-light cube shadows below 256 (true = default; false = stock, A/B only).
	extern bool gg_point_lowres_bias_enable;
	// GGMAX 2026-12-09: SPOT / RECT shadow slope bias level, 0 = stock -4 (default), 1-3 = -2 / -1 / -0.5 (A/B, SET_SHADOW_RES spotbias).
	extern uint32_t gg_spot_shadow_bias_level;
	// GGMAX 2026-12-09: the slope level (default 3 = -0.5) for the opaque casters of a SPOT / RECT light with Double-Sided Shadows
	// ticked - closes the leak at a thin wall's base (A/B: SET_SHADOW_RES dsbias 0-3, 0 = stock).
	extern uint32_t gg_ds_shadow_bias_level;
	// GGMAX 2026-12-09: the level a GG light's "Spotlight Bias" = Default resolves to (3 = -0.5 = the Double-Sided tick's level;
	// harness SET_SHADOW_RES spotdefbias 0-3). Lights with their own level (LightComponent::SetShadowBiasLevel) ignore the tick's bias.
	extern uint32_t gg_spot_default_bias_level;
	// GGMAX BR-0063: GG character objects (ObjectComponent::IsGGCharacter) cast into SPOT / RECT shadow maps with DX11's -4 slope whatever the light's
	// Spotlight Bias (acne rings on a grazing-lit character otherwise). A/B: harness SET_SHADOW_RES charbias 0|1. Default true.
	extern bool gg_character_shadow_dx11_bias;
	// GGMAX 2026-12-09: SPOT shadow camera near plane (> 0 = GG units, < 0 = that fraction of the light range; 0.1 = stock/DX11).
	// The far plane is already the light range. A/B: harness SET_SHADOW_RES spotnear <value>. Default -0.01 (range / 100) since
	// 2026-12-09 for Lee's manual test; stock / DX11 = 0.1.
	extern float gg_spot_shadow_near;
	extern float gg_spot_shadow_near_cap; // GG: the fraction mode's cap in units (harness SET_SHADOWLEVER nearcap)
	// GGMAX 2026-12-09 (Lee: "I love the RIM idea"): a SPOT whose FULL cone is wider than this many degrees draws its shadow
	// into a light-aligned centre map (90 deg, on the light's axis) + 4 rim maps (the forward halves of the 4 side faces),
	// packed in one 3N x N strip, instead of ONE perspective map whose FOV = the cone. 0 = off = stock single map (DX11).
	// A/B: harness SET_SHADOW_RES spotrim <deg> / spotrimface <scale>.
	extern float gg_spot_rim_shadow_deg;
	extern int gg_shadow_cache_fill; // GG: a cached point or rim shadow drawn with every face, no predication (1)
	// Centre face size N = spot setting x this x the distance downscale (default 0.577 = 1/sqrt(3): the 3N x N strip costs the
	// same atlas area as today's square map).
	extern float gg_spot_rim_face_scale;
	// GGMAX BR-0062: true (default) = SPOT / RECT / POINT shadow maps are drawn with depth clip ON (the DX11 fork's state);
	// false = depth clip off like the sun (pre-BR-0062, A/B only, harness SET_SHADOW_LOCALCLIP). The sun is never changed.
	extern bool gg_local_shadow_depthclip;
	// GGMAX BR-0062: CUMULATIVE local light shadow draws on the depth-clip twin / that fell back to depth clip off (instrument).
	extern std::atomic<unsigned int> gg_dbg_local_clip_draws;
	extern std::atomic<unsigned int> gg_dbg_local_clip_fallbacks;
	// GGMAX 2026-12-08 (DX11 parity): true (default) = SPOT shadow casters are culled to a sphere of 1.5x the light's range
	// as well as its frustum (DX11 fork); false = frustum only (pre-2026-12-08, A/B only, harness SET_SPOT_SHADOW_SPHERECULL).
	extern bool gg_spot_shadow_spherecull;
	// CUMULATIVE (instrument): spot shadow map passes rendered, casters queued into them, and frustum-passing casters the
	// range sphere rejected (counted in both A/B arms, so "would reject" is visible with the cull off too).
	extern std::atomic<unsigned int> gg_dbg_spot_shadow_passes;
	extern std::atomic<unsigned int> gg_dbg_spot_shadow_casters;
	extern std::atomic<unsigned int> gg_dbg_spot_shadow_sphererejects;
	// GGMAX 2026-12-08 (Lee): per-light Double-Sided Shadows (LightComponent::SetDoubleSidedShadow, GG light panel). true (default) =
	// honour the per-light flag; false = ignore it (A/B only, harness SET_LIGHT_DSSHADOW_ENABLE). CUMULATIVE counter: local light opaque
	// shadow passes drawn with every caster double-sided.
	extern bool gg_light_doublesided_shadows;
	extern std::atomic<unsigned int> gg_dbg_ds_shadow_passes;
	// GGMAX (BR-0052 review): instrument - debug env-probe range boxes drawn / global-probe boxes skipped, last debug draw.
	extern uint32_t gg_dbg_probe_boxes_drawn;
	extern uint32_t gg_dbg_probe_boxes_global_skipped;
	// GGMAX 3.108: sun shadows of SHADOW_DISTANCE_FADE objects dissolve with their distance fade
	// (false = stock hard cut, for A/B); per-frame count of casters inside their fade band.
	extern bool gg_shadow_distance_fade;
	extern std::atomic<unsigned int> gg_dbg_shadow_fading;
	// GG: the width in world units a shadow starting before its object's own fade dissolves over (1300 at first; 0 its radius)
	extern float gg_shadow_fade_band;
	// GG: the world units a small sun caster's shadow fades out over past the sun's third cascade's start (0 the old cut)
	extern float gg_sun_small_fade_band;
	extern int gg_sun_far_casters; // GG: 0 the sun's far cascades empty, 1 the terrain, 2 and the large objects in the fourth
	extern float gg_sun_far_caster_size;
	extern float gg_sun_far_fade_band;
	extern std::atomic<unsigned int> gg_dbg_sun_far_casters;
	// GG: the sun's shadow caster census (off until asked: harness SHADOW_CENSUS) and its last gather as text
	extern bool gg_shadow_census;
	void GetSunShadowCensus(std::string& out);
	// GG: a local shadow's alpha as packed into its light's colour and its atlas rect (x, y, w, h), and the frames since; false if
	// never recorded (only while gg_shadow_census is on)
	bool GetLocalShadowDrawn(wi::ecs::Entity e, float& alpha, int rect[4], uint64_t& age);
	// GGMAX 2.31: per-MESH draw tracer for the harness WHYNOTDRAWN command. Set gg_dbg_watch_mesh
	// to a mesh index to arm it (-1 = off, zero cost). Counters are per RENDERPASS, so a mesh that
	// draws in SHADOW but not in MAIN — the "no mesh, perfect shadow" signature — is visible at a
	// glance. `nofilter` is the per-SUBSET material reject and `nopso` the silent missing-variant
	// skip; neither is observable from any per-object instrument.
	extern int gg_dbg_watch_mesh;
	// GGMAX 2.32: queue-build reject attribution for the watched mesh (DrawScene, per pass).
	// SEEN must equal the sum of the other seven — if it does not, distrust the tracer, not the bug.
	enum GG_QSTAGE { GG_Q_SEEN = 0, GG_Q_OCCLUDED, GG_Q_NOTRENDERABLE, GG_Q_FOREGROUND,
		GG_Q_NOTMAINCAM, GG_Q_NOREFLECT, GG_Q_FILTER, GG_Q_FADE, GG_Q_ADDED, GG_Q_COUNT };
	extern std::atomic<uint32_t> gg_dbg_watch_q[wi::enums::RENDERPASS_COUNT][GG_Q_COUNT];
	extern std::atomic<uint32_t> gg_dbg_watch_batches[wi::enums::RENDERPASS_COUNT];
	extern std::atomic<uint32_t> gg_dbg_watch_instances[wi::enums::RENDERPASS_COUNT];
	extern std::atomic<uint32_t> gg_dbg_watch_nobuffer[wi::enums::RENDERPASS_COUNT];
	extern std::atomic<uint32_t> gg_dbg_watch_subsets[wi::enums::RENDERPASS_COUNT];
	extern std::atomic<uint32_t> gg_dbg_watch_nofilter[wi::enums::RENDERPASS_COUNT];
	extern std::atomic<uint32_t> gg_dbg_watch_nopso[wi::enums::RENDERPASS_COUNT];
	extern std::atomic<uint32_t> gg_dbg_watch_draws[wi::enums::RENDERPASS_COUNT];
	uint64_t GG_GetForceDepthDrawCount();
	// GG: a custom pixel shader material asking for no depth drawn without it (the editor's floor grid, #279), and its draws
	extern bool gg_customps_nodepth;
	extern std::atomic<uint64_t> gg_dbg_customps_draws, gg_dbg_customps_nopso;

	constexpr uint8_t raytracing_inclusion_mask_shadow = 1 << 0;
	constexpr uint8_t raytracing_inclusion_mask_reflection = 1 << 1;

	constexpr uint32_t CombineStencilrefs(wi::enums::STENCILREF engineStencilRef, uint8_t userStencilRef)
	{
		return (userStencilRef << 4) | static_cast<uint8_t>(engineStencilRef);
	}
	constexpr XMUINT2 GetEntityCullingTileCount(XMUINT2 internalResolution)
	{
		return XMUINT2(
			(internalResolution.x + TILED_CULLING_BLOCKSIZE - 1) / TILED_CULLING_BLOCKSIZE,
			(internalResolution.y + TILED_CULLING_BLOCKSIZE - 1) / TILED_CULLING_BLOCKSIZE
		);
	}
	constexpr XMUINT2 GetVisibilityTileCount(XMUINT2 internalResolution)
	{
		return XMUINT2(
			(internalResolution.x + VISIBILITY_BLOCKSIZE - 1) / VISIBILITY_BLOCKSIZE,
			(internalResolution.y + VISIBILITY_BLOCKSIZE - 1) / VISIBILITY_BLOCKSIZE
		);
	}

	const wi::graphics::Sampler* GetSampler(wi::enums::SAMPLERTYPES id);
	const wi::graphics::Shader* GetShader(wi::enums::SHADERTYPE id);
	const wi::graphics::InputLayout* GetInputLayout(wi::enums::ILTYPES id);
	const wi::graphics::RasterizerState* GetRasterizerState(wi::enums::RSTYPES id);
	const wi::graphics::DepthStencilState* GetDepthStencilState(wi::enums::DSSTYPES id);
	const wi::graphics::BlendState* GetBlendState(wi::enums::BSTYPES id);
	const wi::graphics::GPUBuffer* GetBuffer(wi::enums::BUFFERTYPES id);
	const wi::graphics::Texture* GetTexture(wi::enums::TEXTYPES id);

	// Returns a buffer preinitialized for quad index buffer laid out as:
	//	vertexID * 4 + [0, 1, 2, 2, 1, 3]
	//	Note: it will return 16-bit or 32-bit index buffer depending on max_quad_count
	const wi::graphics::GPUBuffer& GetIndexBufferForQuads(uint32_t max_quad_count);

	struct BufferSuballocation
	{
		wi::graphics::GPUBuffer alias;
		wi::allocator::PageAllocator::Allocation allocation;
		inline bool IsValid() const { return allocation.IsValid(); }
	};
	// Sub-allocate (thread-safe) from a global GPU buffer for memory aliasing purpose:
	//	The buffer will be DEFAULT usage, useable as vertex buffer, index buffer, shader resource and unordered access
	//	The purpose is to suballocate smaller GPUBuffers inside a larger GPUBuffer and bind the large GPUBuffer once as index buffer,
	//	while the small buffers can be allocated/deallocated from it with memory aliasing and also used regularly by themselves
	//	GG: placed_desc is the buffer that will be placed there (CreateBuffer's alias); with it the pool can give a tight
	//	buffer its own size in 4 KB pages where the device has tight alignment, not 64 KB at least
	BufferSuballocation SuballocateGPUBuffer(uint64_t size, const wi::graphics::GPUBufferDesc* placed_desc = nullptr);
	uint32_t GG_GetSuballocatorPageSize(); // GG: the pool's page in bytes: 65536, or 4096 with tight alignment
	void UpdateGPUSuballocator(); // called every frame for deferred release of GPU suballocations
	// GGMAX 1.70 (VRAM census): mesh-data suballocator occupancy — blocks (256MB each), total and free bytes
	void GG_GetSuballocatorStats(unsigned int* out_blocks, unsigned long long* out_total_bytes, unsigned long long* out_free_bytes);

	void ModifyObjectSampler(const wi::graphics::SamplerDesc& desc);

	// Initializes the renderer
	void Initialize();

	// Clears the scene and the associated renderer resources
	void ClearWorld(wi::scene::Scene& scene);

	// Returns the shader binary directory
	const std::string& GetShaderPath();
	// Sets the shader binary directory
	void SetShaderPath(const std::string& path);
	// Returns the shader source directory
	const std::string& GetShaderSourcePath();
	// Sets the shader source directory
	void SetShaderSourcePath(const std::string& path);
	// Reload shaders
	void ReloadShaders();
	// Returns how many shaders are embedded (if wiShaderDump.h is used)
	//	wiShaderDump.h can be generated by OfflineShaderCompiler.exe using shaderdump argument
	size_t GetShaderDumpCount();
	size_t GetShaderErrorCount();
	size_t GetShaderMissingCount();

	bool LoadShader(
		wi::graphics::ShaderStage stage,
		wi::graphics::Shader& shader,
		const std::string& filename,
		wi::graphics::ShaderModel minshadermodel = wi::graphics::ShaderModel::SM_6_0,
		const wi::vector<std::string>& permutation_defines = {}
	);

	// Whether background pipeline compilations are active (returns number of active jobs)
	int IsPipelineCreationActive();

	struct Visibility
	{
		// User fills these:
		uint32_t layerMask = ~0u;
		const wi::scene::Scene* scene = nullptr;
		const wi::scene::CameraComponent* camera = nullptr;
		enum FLAGS
		{
			EMPTY = 0,
			ALLOW_OBJECTS = 1 << 0,
			ALLOW_LIGHTS = 1 << 1,
			ALLOW_DECALS = 1 << 2,
			ALLOW_ENVPROBES = 1 << 3,
			ALLOW_EMITTERS = 1 << 4,
			ALLOW_HAIRS = 1 << 5,
			ALLOW_COLLIDERS = 1 << 6,
			ALLOW_REQUEST_REFLECTION = 1 << 7,
			ALLOW_OCCLUSION_CULLING = 1 << 8,
			ALLOW_SHADOW_ATLAS_PACKING = 1 << 9,

			ALLOW_EVERYTHING = ~0u
		};
		uint32_t flags = EMPTY;
		// GG: the DX11 build's apparent size cull for this view: an object whose bounding box's largest face area over its
		// squared distance from the camera is at or below this is not drawn; 0 off (see gg_apparent_area_cull)
		float gg_min_apparent_area = 0.0f;

		// wi::renderer::UpdateVisibility() fills these:
		wi::primitive::Frustum frustum;
		wi::vector<uint32_t> visibleObjects;
		wi::vector<uint32_t> gg_candidates; // GG (#332): the objects in the cells this view meets
		wi::vector<uint32_t> visibleDecals;
		wi::vector<uint32_t> visibleEnvProbes;
		wi::vector<uint32_t> visibleEmitters;
		wi::vector<uint32_t> visibleHairs;
		wi::vector<uint32_t> visibleLights;
		wi::vector<wi::scene::ColliderComponent> visibleColliders;
		wi::rectpacker::State shadow_packer;
		wi::rectpacker::Rect rain_blocker_shadow_rect;
		wi::vector<wi::rectpacker::Rect> visibleLightShadowRects;

		std::atomic<uint32_t> object_counter;
		std::atomic<uint32_t> light_counter;

		wi::SpinLock locker;
		bool planar_reflection_visible = false;
		float closestRefPlane = std::numeric_limits<float>::max();
		XMFLOAT4 reflectionPlane = XMFLOAT4(0, 1, 0, 0);
		std::atomic_bool volumetriclight_request{ false };
		std::atomic_bool transparents_visible{ false };
		std::atomic_bool mesh_blend_visible{ false };
		XMFLOAT4 gg_mesh_blend_part = XMFLOAT4(1, 1, 0, 0); // GG (#312): the part of the picture the blended objects near by cover, 0-1: left, top, right, bottom

		// GGMAX: the frame's shader entities and their matrices, filled by UpdatePerFrameData and uploaded by UpdateRenderData into
		// GPU buffers of this view's own (the frame constant buffer held them, 256 at most); mutable as both take a const view
		mutable wi::vector<ShaderEntity> entityArray;
		mutable wi::vector<XMFLOAT4X4> matrixArray;
		mutable uint32_t entityArrayCount = 0;
		mutable uint32_t matrixArrayCount = 0;
		mutable wi::graphics::GPUBuffer entityBuffer;
		mutable wi::graphics::GPUBuffer matrixBuffer;

		void Clear()
		{
			visibleObjects.clear();
			visibleLights.clear();
			visibleDecals.clear();
			visibleEnvProbes.clear();
			visibleEmitters.clear();
			visibleHairs.clear();
			visibleColliders.clear();

			object_counter.store(0);
			light_counter.store(0);

			closestRefPlane = std::numeric_limits<float>::max();
			planar_reflection_visible = false;
			volumetriclight_request.store(false);
			transparents_visible.store(false);
			mesh_blend_visible.store(false);
			gg_mesh_blend_part = XMFLOAT4(1, 1, 0, 0);
		}

		bool IsRequestedPlanarReflections() const
		{
			return planar_reflection_visible;
		}
		bool IsRequestedVolumetricLights() const
		{
			return volumetriclight_request.load();
		}
		bool IsTransparentsVisible() const
		{
			return transparents_visible.load();
		}
		bool IsMeshBlendVisible() const
		{
			return mesh_blend_visible.load();
		}
	};

	// Performs frustum culling.
	void UpdateVisibility(Visibility& vis);
	// Prepares the scene for rendering
	void UpdatePerFrameData(
		wi::scene::Scene& scene,
		const Visibility& vis,
		FrameCB& frameCB,
		float dt
	);
	// Updates the GPU state according to the previously called UpdatePerFrameData()
	void UpdateRenderData(
		const Visibility& vis,
		const FrameCB& frameCB,
		wi::graphics::CommandList cmd
	);

	// Updates those GPU states that can be async
	void UpdateRenderDataAsync(
		const Visibility& vis,
		const FrameCB& frameCB,
		wi::graphics::CommandList cmd
	);

	// Copies the texture streaming requests from GPU to CPU
	void TextureStreamingReadbackCopy(
		const wi::scene::Scene& scene,
		wi::graphics::CommandList cmd
	);

	// Updates the ocean, can be on async compute
	void UpdateOcean(
		const Visibility& vis,
		wi::graphics::CommandList cmd
	);
	// Readback the ocean, can be on async compute or async copy
	void ReadbackOcean(
		const Visibility& vis,
		wi::graphics::CommandList cmd
	);

	void UpdateRaytracingAccelerationStructures(const wi::scene::Scene& scene, wi::graphics::CommandList cmd);

	// Binds all common constant buffers and samplers that may be used in all shaders
	void BindCommonResources(wi::graphics::CommandList cmd);
	// GGMAX 3.121: a per-command-list replacement for the frame constants. While set for cmd,
	// BindCommonResources(cmd) binds this buffer/offset at CBSLOT_RENDERER_FRAME instead of the shared
	// frame CB - so DrawScene, DrawSky, the tiled light culling and every other pass that re-binds the
	// frame constants on entry keep the caller's copy. Binding a copy once was not enough: DrawScene and
	// DrawSky call BindCommonResources first thing, so the 3.97 render-to-texture override never reached
	// a single draw. Thread-local and keyed on cmd: set and clear it on the thread that records cmd, and
	// clear it before that command list is finished. Set also binds it immediately.
	void GG_SetFrameCBOverride(wi::graphics::CommandList cmd, const wi::graphics::GPUBuffer& buffer, uint64_t offset);
	void GG_ClearFrameCBOverride(wi::graphics::CommandList cmd);
	// True while cmd has an override set (3.121: RenderMeshes skips Super Quick for such a list).
	bool GG_HasFrameCBOverride(wi::graphics::CommandList cmd);
	// Updates the per camera constant buffer need to call for each different camera that is used when calling DrawScene() and the like
	//	camera_previous : camera from previous frame, used for reprojection effects.
	//	camera_reflection : camera that renders planar reflection
	void BindCameraCB(
		const wi::scene::CameraComponent& camera,
		const wi::scene::CameraComponent& camera_previous,
		const wi::scene::CameraComponent& camera_reflection,
		wi::graphics::CommandList cmd
	);
	// GG: as BindCameraCB, with the linear depth the shaders read (texture_lineardepth) given by its descriptor index
	void GG_BindCameraCB_LinearDepth(
		const wi::scene::CameraComponent& camera,
		const wi::scene::CameraComponent& camera_previous,
		const wi::scene::CameraComponent& camera_reflection,
		int lineardepth_index,
		wi::graphics::CommandList cmd
	);


	enum DRAWSCENE_FLAGS
	{
		DRAWSCENE_OPAQUE = 1 << 0, // include opaque objects
		DRAWSCENE_TRANSPARENT = 1 << 1, // include transparent objects
		DRAWSCENE_OCCLUSIONCULLING = 1 << 2, // enable skipping objects based on occlusion culling results
		DRAWSCENE_TESSELLATION = 1 << 3, // enable tessellation
		DRAWSCENE_HAIRPARTICLE = 1 << 4, // include hair particles
		DRAWSCENE_IMPOSTOR = 1 << 5, // include impostors
		DRAWSCENE_OCEAN = 1 << 6, // include ocean
		DRAWSCENE_SKIP_PLANAR_REFLECTION_OBJECTS = 1 << 7, // don't draw subsets which have planar reflection material
		DRAWSCENE_FOREGROUND_ONLY = 1 << 8, // only include objects that are tagged as foreground
		DRAWSCENE_MAINCAMERA = 1 << 9, // If this is active, then ObjectComponent with SetNotVisibleInMainCamera(true) won't be drawn
		DRAWSCENE_WIREFRAME_OVERLAY = 1 << 10, // draw wireframe overlay
		DRAWSCENE_GG_SECOND_CHANCE = 1 << 12, // GGMAX BR-0056: draw ONLY the occlusion-culled objects that have a query this frame, each predicated on it
		DRAWSCENE_GG_WEAPON_FRONT = 1 << 13, // GG: with the prepass and transparents: only the first person weapon's front faces, over its stamp (gg_weapon_front_stamp)
	};

	// GGMAX BR-0056: may a second-chance pass run for this visibility this frame? (setting on, occlusion culling on and
	// allowed for vis, predication supported, culling camera not frozen, query heap valid). The caller also needs the
	// queries of THIS frame resolved into queryPredicationBuffer earlier on the same queue (RenderPath3D: merged list).
	bool GG_OcclusionSecondChanceActive(const Visibility& vis);

	// Draw the world from a camera. You must call BindCameraCB() at least once in this command list prior to this
	void DrawScene(
		const Visibility& vis,
		wi::enums::RENDERPASS renderPass,
		wi::graphics::CommandList cmd,
		uint32_t flags = DRAWSCENE_OPAQUE
	);

	// Process deferred requests such as AddDeferredMIPGen and AddDeferredBlockCompression:
	void ProcessDeferredTextureRequests(wi::graphics::CommandList cmd);

	// Compute volumetric cloud shadow data
	void ComputeVolumetricCloudShadows(
		wi::graphics::CommandList cmd,
		const wi::graphics::Texture* weatherMapFirst = nullptr,
		const wi::graphics::Texture* weatherMapSecond = nullptr
	);

	// Compute essential SkyAtmosphere textures for lighting, skyviewlut and cameravolume.
	void ComputeSkyAtmosphereTextures(wi::graphics::CommandList cmd);
	// Update SkyViewLut independently, used primarily for environtment probes.
	void ComputeSkyAtmosphereSkyViewLut(wi::graphics::CommandList cmd);
	// Update CameraVolumeLut independently, used primarily for environtment probes.
	void ComputeSkyAtmosphereCameraVolumeLut(wi::graphics::CommandList cmd);

	// Draw skydome centered to camera.
	void DrawSky(const wi::scene::Scene& scene, wi::graphics::CommandList cmd);
	// Draw shadow maps for each visible light that has associated shadow maps
	void DrawSun(wi::graphics::CommandList cmd);
	// Draw shadow maps for each visible light that has associated shadow maps
	void DrawShadowmaps(
		const Visibility& vis,
		wi::graphics::CommandList cmd
	);
	// Draw debug world. You must also enable what parts to draw, eg. SetToDrawGridHelper, etc, see implementation for details what can be enabled.
	void DrawDebugWorld(
		const wi::scene::Scene& scene,
		const wi::scene::CameraComponent& camera,
		const wi::Canvas& canvas,
		wi::graphics::CommandList cmd
	);
	// Draw wireframe overlay on top of scene geometry when wireframe mode is enabled
	void DrawWireframeOverlay(
		const Visibility& vis,
		wi::enums::RENDERPASS renderPass,
		wi::graphics::CommandList cmd
	);
	// Draw Soft offscreen particles.
	void DrawSoftParticles(
		const Visibility& vis,
		bool distortion, 
		wi::graphics::CommandList cmd
	);
	// GG: the emitters marked for half resolution (a layer's option bit 8) drawn together into a quarter of the pixels after
	// the transparent pass and laid over the scene by depth; on by default (the host's SetParticleHalfResolution)
	void SetParticleHalfResolutionEnabled(bool value);
	bool GetParticleHalfResolutionEnabled();
	// GG: while the temporal AA is on, the soft particles are drawn apart and laid over its resolved picture
	// (Postprocess_GGParticleComposite), so its history neither averages sparks away nor smears flames (on by default);
	// the render path says each frame whether this frame's go apart
	void SetParticlesAfterTAAEnabled(bool value);
	bool GetParticlesAfterTAAEnabled();
	void SetParticlesAfterTAAThisFrame(bool value);
	bool GetParticlesAfterTAAThisFrame();
	// the full resolution soft particles that go apart this frame, back to front into the bound full resolution target
	bool HasLateParticles(const Visibility& vis);
	void DrawSoftParticles_Late(const Visibility& vis, wi::graphics::CommandList cmd);
	// GG: the sun's forward scattering on lit particle layers: a cloud with the sun behind it glows, brightest looking toward
	// the sun through it; 0 off (the default), 1 the phase function as it is
	void SetParticleScatter(float value);
	float GetParticleScatter();
	bool HasHalfResolutionParticles(const Visibility& vis);
	void DrawSoftParticles_Half(const Visibility& vis, wi::graphics::CommandList cmd);
	void DrawParticleHalfComposite(const wi::graphics::Texture& particleHalf, wi::graphics::CommandList cmd);
	// GGMAX BR-0028: DX11's order, WPE emitters between the transparent meshes (window, particle, window): opened round the
	// main camera's transparent DrawScene, RenderMeshes draws every emitter farther than the batch it is about to draw and
	// DrawSoftParticles those left. gg_wpe_interleave = 0 the stock order (all emitters after all transparents)
	extern int gg_wpe_interleave;
	uint64_t GG_GetWPEInterleaveDrawCount();
	void GG_EmitterInterleaveBegin(const Visibility& vis, wi::graphics::CommandList cmd);
	void GG_EmitterInterleaveEnd(wi::graphics::CommandList cmd);
	// Draw the sprites and fonts from the scene
	void DrawSpritesAndFonts(
		const wi::scene::Scene& scene,
		const wi::scene::CameraComponent& camera,
		bool distortion,
		wi::graphics::CommandList cmd
	);
	// Draw simple light visualizer geometries
	//	instance_replication is used to render them into multiple texture slices
	void DrawLightVisualizers(
		const Visibility& vis,
		wi::graphics::CommandList cmd,
		uint32_t instance_replication = 1
	);
	// Draw volumetric light scattering effects
	void DrawVolumeLights(
		const Visibility& vis,
		wi::graphics::CommandList cmd
	);
	// the lens flare takes its light's hue (0 white as before, 1 the light's) and its brightness against a reference
	// intensity (0 none as before, 1 full); the reference is the level's sun intensity
	void SetLensFlareLightColour(float hue, float brightness);
	float GetLensFlareLightHue();
	float GetLensFlareLightBrightness();
	void SetLensFlareEnergyReference(float energy);
	// Draw Lens Flares for lights that have them enabled
	void DrawLensFlares(
		const Visibility& vis,
		wi::graphics::CommandList cmd,
		const wi::graphics::Texture* texture_directional_occlusion = nullptr
	);
	// Call once per frame to re-render out of date environment probes
	void RefreshEnvProbes(const Visibility& vis, wi::graphics::CommandList cmd);
	// Call once per frame to re-render out of date impostors
	void RefreshImpostors(const wi::scene::Scene& scene, wi::graphics::CommandList cmd);
	// Call once per frame to render lightmaps
	void RefreshLightmaps(const wi::scene::Scene& scene, wi::graphics::CommandList cmd);
	// Call once per frame to render wetmaps
	void RefreshWetmaps(const Visibility& vis, wi::graphics::CommandList cmd);
	// Call once per frame to render PaintDecalIntoMeshSpaceTexture requests
	void PaintDecals(const wi::scene::Scene& scene, wi::graphics::CommandList cmd);

	// Run a compute shader that will resolve a MSAA depth buffer to a single-sample texture
	void ResolveMSAADepthBuffer(const wi::graphics::Texture& dst, const wi::graphics::Texture& src, wi::graphics::CommandList cmd);
	void DownsampleDepthBuffer(const wi::graphics::Texture& src, wi::graphics::CommandList cmd);

	struct TiledLightResources
	{
		XMUINT2 tileCount = {};
		wi::graphics::GPUBuffer entityTiles; // culled entity indices
	};
	void CreateTiledLightResources(TiledLightResources& res, XMUINT2 resolution);
	// Compute light grid tiles
	void ComputeTiledLightCulling(
		const TiledLightResources& res,
		const Visibility& vis,
		const wi::graphics::Texture& debugUAV,
		wi::graphics::CommandList cmd
	);

	struct LuminanceResources
	{
		wi::graphics::GPUBuffer luminance; // result luminance value
	};
	void CreateLuminanceResources(LuminanceResources& res, XMUINT2 resolution);
	void ComputeLuminance(
		const LuminanceResources& res,
		const wi::graphics::Texture& sourceImage,
		wi::graphics::CommandList cmd,
		float adaption_rate = 1,
		float eyeadaptionkey = 0.115f,
		float exposure_min = 0, // GG: the adapted exposure's floor and ceiling, 0 none
		float exposure_max = 0
	);

	struct BloomResources
	{
		wi::graphics::Texture texture_bloom;
		wi::graphics::Texture texture_temp;
	};
	void CreateBloomResources(BloomResources& res, XMUINT2 resolution);
	void ComputeBloom(
		const BloomResources& res,
		const wi::graphics::Texture& input,
		wi::graphics::CommandList cmd,
		float threshold = 1.0f, // cutoff value, pixels below this will not contribute to bloom
		float exposure = 1.0f,
		const wi::graphics::GPUBuffer* buffer_luminance = nullptr,
		float cap = 10.0f, // the brightest a pixel counts for
		bool before_exposure = false, // the threshold and cap taken on the scene's own values, the exposure applied after
		float strength = 1.0f, // how strongly the bloom is added, applied here as the blur and the tonemap's taps are linear
		float screen_cap = 0.0f // GG: the most a pixel adds after the exposure and strength (0 none)
	);
	// the screen-space lens flare from the image's own bright spots (missiles, explosions, fire): ghosts mirrored through
	// the centre and a halo ring, from a bright pass with its own threshold and cap at a quarter of the resolution, taken
	// on the scene's own values, the sky left out on request (the sun has its own flare); the tonemap adds texture_flare
	struct ScreenLensFlareResources
	{
		wi::graphics::Texture texture_bright;
		wi::graphics::Texture texture_temp;
		wi::graphics::Texture texture_flare;
	};
	void CreateScreenLensFlareResources(ScreenLensFlareResources& res, XMUINT2 resolution);
	void ComputeScreenLensFlare(
		const ScreenLensFlareResources& res,
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& depth,
		wi::graphics::CommandList cmd,
		float threshold,
		float cap,
		float spacing, // how far apart the ghosts are
		float halo, // the halo ring's radius
		bool nosky, // the sky left out
		const wi::graphics::Texture* texture_bloom = nullptr, // the bloom the tonemap adds, so what blooms flares
		float exposure = 1.0f, // the exposure the bloom was scaled by
		const wi::graphics::GPUBuffer* buffer_luminance = nullptr,
		float bloom_radius = 0
	);
	// adds the flare ComputeScreenLensFlare made to the HDR image, before the bloom and the tone map
	void Postprocess_ScreenLensFlare(
		const ScreenLensFlareResources& res,
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float intensity
	);

	void ComputeShadingRateClassification(
		const wi::graphics::Texture& output,
		const wi::graphics::Texture& debugUAV,
		wi::graphics::CommandList cmd
	);

	struct VisibilityResources
	{
		XMUINT2 tile_count = {};
		wi::graphics::GPUBuffer bins;
		wi::graphics::GPUBuffer binned_tiles;
		wi::graphics::Texture texture_payload_0;
		wi::graphics::Texture texture_payload_1;
		wi::graphics::Texture texture_normals;
		wi::graphics::Texture texture_roughness;

		// You can request any of these extra outputs to be written by VisibilityResolve:
		const wi::graphics::Texture* depthbuffer = nullptr; // depth buffer that matches with post projection
		const wi::graphics::Texture* lineardepth = nullptr; // depth buffer in linear space in [0,1] range
		const wi::graphics::Texture* primitiveID_resolved = nullptr; // resolved from MSAA texture_visibility input

		inline bool IsValid() const { return bins.IsValid(); }
	};
	// GGMAX: include_payload=false skips texture_payload_0/1 (32 B/pixel — ~39 MB at 1536x801).
	// The payloads are written/read ONLY by Visibility_Surface + Visibility_Shade, which run
	// solely under visibility_shading_in_compute; SSR & co. use Visibility_Surface_Reduced,
	// which needs just normals/roughness. Pass visibility_shading_in_compute here.
	void CreateVisibilityResources(VisibilityResources& res, XMUINT2 resolution, bool include_payload = true);
	void Visibility_Prepare(
		const VisibilityResources& res,
		const wi::graphics::Texture& input_primitiveID, // can be MSAA
		const wi::graphics::Texture& input_customDepth, // GGMAX 3.77: depth for ID-less draws
		wi::graphics::CommandList cmd
	);
	// GG: Visibility_Prepare's resolve again, writing only a linear depth (one mip, single sample): the AO's depth made from the
	// primitive IDs the prepass left before the first person weapon's depth stamp; where they match the IDs after it (all but the
	// stamp's pixels) the frame's own linear depth is taken
	void GG_Visibility_ResolveLinearDepth(
		const wi::graphics::Texture& input_primitiveID,
		const wi::graphics::Texture& input_customDepth,
		const wi::graphics::Texture& input_primitiveID_withweapon,
		const wi::graphics::Texture& input_lineardepth_withweapon,
		const wi::graphics::Texture& output_lineardepth,
		wi::graphics::CommandList cmd
	);
	void Visibility_Surface(
		const VisibilityResources& res,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd
	);
	void Visibility_Surface_Reduced(
		const VisibilityResources& res,
		wi::graphics::CommandList cmd
	);
	void Visibility_Shade(
		const VisibilityResources& res,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd
	);
	void Visibility_Velocity(
		const wi::graphics::Texture& output,
		const wi::graphics::Texture& input_customDepth, // GG: prepass RT1, the GG draws' depth (can be MSAA)
		const wi::graphics::Texture& input_customMotion, // GG: prepass RT2, their own motion (can be MSAA)
		wi::graphics::CommandList cmd
	);

	enum class PostProcessQuality
	{
		Low,
		Medium,
		High
	};
	inline constexpr uint32_t quality_downscalefactor(PostProcessQuality quality)
	{
		switch (quality)
		{
		case wi::renderer::PostProcessQuality::Low:
			return 4;
		case wi::renderer::PostProcessQuality::Medium:
			return 2;
		case wi::renderer::PostProcessQuality::High:
		default:
			break;
		}
		return 1;
	}

	// Surfel GI: diffuse GI with ray tracing from surfels
	struct SurfelGIResources
	{
		wi::graphics::Texture result_halfres;
		wi::graphics::Texture result;
	};
	void CreateSurfelGIResources(SurfelGIResources& res, XMUINT2 resolution);
	void SurfelGI_Coverage(
		const SurfelGIResources& res,
		const wi::scene::Scene& scene,
		const wi::graphics::Texture& lineardepth,
		const wi::graphics::Texture& debugUAV,
		wi::graphics::CommandList cmd
	);
	void SurfelGI(
		const SurfelGIResources& res,
		const wi::scene::Scene& scene,
		wi::graphics::CommandList cmd
	);

	// DDGI: Dynamic Diffuse Global Illumination (probe-based ray tracing)
	void DDGI(
		const wi::scene::Scene& scene,
		wi::graphics::CommandList cmd
	);

	// VXGI: Voxel-based Global Illumination (voxel cone tracing-based)
	struct VXGIResources
	{
		wi::graphics::Texture diffuse;
		wi::graphics::Texture specular;
		mutable bool pre_clear = true;

		bool IsValid() const { return diffuse.IsValid(); }
	};
	void CreateVXGIResources(VXGIResources& res, XMUINT2 resolution);
	void VXGI_Voxelize(
		const Visibility& vis,
		wi::graphics::CommandList cmd
	);
	// Resolve VXGI to screen
	void VXGI_Resolve(
		const VXGIResources& res,
		const wi::scene::Scene& scene,
		wi::graphics::Texture texture_lineardepth,
		wi::graphics::CommandList cmd
	);

	void Postprocess_Blur_Gaussian(
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& temp,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		int mip_src = -1,
		int mip_dst = -1,
		bool wide = false,
		bool gg_black_edge = false	// GG: taps past the image's edge read black (the bloom), not the edge again
	);
	void Postprocess_Blur_Bilateral(
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& lineardepth,
		const wi::graphics::Texture& temp,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float depth_threshold = 1.0f,
		int mip_src = -1,
		int mip_dst = -1,
		bool wide = false
	);
	struct SSAOResources
	{
		wi::graphics::Texture temp;
	};
	void CreateSSAOResources(SSAOResources& res, XMUINT2 resolution);
	void Postprocess_SSAO(
		const SSAOResources& res,
		const wi::graphics::Texture& output,
		const wi::graphics::Texture& lineardepth,
		wi::graphics::CommandList cmd,
		float range = 1.0f,
		uint32_t samplecount = 16,
		float power = 1.0f
	);
	void Postprocess_HBAO(
		const SSAOResources& res,
		const wi::scene::CameraComponent& camera,
		const wi::graphics::Texture& lineardepth,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float power = 1.0f
		);
	struct MSAOResources
	{
		mutable bool cleared = false;
		wi::graphics::Texture texture_lineardepth_downsize1;
		wi::graphics::Texture texture_lineardepth_tiled1;
		wi::graphics::Texture texture_lineardepth_downsize2;
		wi::graphics::Texture texture_lineardepth_tiled2;
		wi::graphics::Texture texture_lineardepth_downsize3;
		wi::graphics::Texture texture_lineardepth_tiled3;
		wi::graphics::Texture texture_lineardepth_downsize4;
		wi::graphics::Texture texture_lineardepth_tiled4;
		wi::graphics::Texture texture_ao_merged1;
		wi::graphics::Texture texture_ao_hq1;
		wi::graphics::Texture texture_ao_smooth1;
		wi::graphics::Texture texture_ao_merged2;
		wi::graphics::Texture texture_ao_hq2;
		wi::graphics::Texture texture_ao_smooth2;
		wi::graphics::Texture texture_ao_merged3;
		wi::graphics::Texture texture_ao_hq3;
		wi::graphics::Texture texture_ao_smooth3;
		wi::graphics::Texture texture_ao_merged4;
		wi::graphics::Texture texture_ao_hq4;
	};
	void CreateMSAOResources(MSAOResources& res, XMUINT2 resolution);
	void Postprocess_MSAO(
		const MSAOResources& res,
		const wi::scene::CameraComponent& camera,
		const wi::graphics::Texture& lineardepth,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float power = 1.0f
		);
	struct RTAOResources
	{
		wi::graphics::Texture normals;
		wi::graphics::Texture denoised;

		mutable int frame = 0;
		wi::graphics::GPUBuffer tiles;
		wi::graphics::GPUBuffer metadata;
		wi::graphics::Texture scratch[2];
		wi::graphics::Texture moments[2];
	};
	void CreateRTAOResources(RTAOResources& res, XMUINT2 resolution);
	void Postprocess_RTAO(
		const RTAOResources& res,
		const wi::scene::Scene& scene,
		const wi::graphics::Texture& lineardepth,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float range = 1.0f,
		float power = 1.0f
	);
	struct RTDiffuseResources
	{
		mutable int frame = 0;
		PostProcessQuality quality = PostProcessQuality::Medium;
		wi::graphics::Texture texture_rayIndirectDiffuse;
		wi::graphics::Texture texture_spatial;
		wi::graphics::Texture texture_spatial_variance;
		wi::graphics::Texture texture_temporal[2];
		wi::graphics::Texture texture_temporal_variance[2];
	};
	void CreateRTDiffuseResources(RTDiffuseResources& res, XMUINT2 resolution, PostProcessQuality quality = PostProcessQuality::Medium);
	void Postprocess_RTDiffuse(
		const RTDiffuseResources& res,
		const wi::scene::Scene& scene,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float range = 1000.0f
	);
	struct SSGIResources
	{
		mutable bool cleared = false;
		wi::graphics::Texture texture_atlas_depth;
		wi::graphics::Texture texture_atlas_color;
		wi::graphics::Texture texture_depth_mips;
		wi::graphics::Texture texture_normal_mips;
		wi::graphics::Texture texture_diffuse_mips;
	};
	void CreateSSGIResources(SSGIResources& res, XMUINT2 resolution);
	void Postprocess_SSGI(
		const SSGIResources& res,
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& input_depth,
		const wi::graphics::Texture& input_normal,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float depthRejection = 8,
		float unitsPerMetre = 1,	// GG: the world's units in a metre (GameGuru 39.37): the rejection, thickness and falloff are in metres
		float lightThreshold = 1,	// GG: only pixels brighter than this give light (stock 1: lights only)
		float strength = 1,			// GG: the result scaled
		bool skyLight = true,		// GG: whether the sky on screen gives light (stock: yes; its light is in the ambient already)
		float lightCap = 1000,		// GG: the brightest light a pixel gives (stock 1000); the GI reads the frame before, its own bounce in it, so a
								// strength over 1 with lamp-bright pixels ran away into a white haze
		bool noWeapon = false		// GG: the first person gun left out (its pixels the scene behind them, giving no light)
	);
	struct RTReflectionResources
	{
		mutable int frame = 0;
		PostProcessQuality quality = PostProcessQuality::Medium;
		wi::graphics::Texture texture_rayIndirectSpecular;
		wi::graphics::Texture texture_rayDirectionPDF;
		wi::graphics::Texture texture_rayLengths;
		wi::graphics::Texture texture_resolve;
		wi::graphics::Texture texture_resolve_variance;
		wi::graphics::Texture texture_resolve_reprojectionDepth;
		wi::graphics::Texture texture_temporal[2];
		wi::graphics::Texture texture_temporal_variance[2];
	};
	void CreateRTReflectionResources(RTReflectionResources& res, XMUINT2 resolution, PostProcessQuality quality = PostProcessQuality::Medium);
	void Postprocess_RTReflection(
		const RTReflectionResources& res,
		const wi::scene::Scene& scene,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float range = 1000.0f,
		float roughnessCutoff = 0.5f,
		const struct SSRResources* gg_seen = nullptr
	);
	// GG (#313): gg_seen, the screen's own rays traced first (Postprocess_SSR's gg_rays_only, at the same quality): a pixel whose ray meets what
	// is on screen takes that, GameGuru's trees too, which are in no ray tracing scene, and only the rest are traced. false as before
	extern bool gg_rt_screen_first;
	// GG (#313): of those, only surfaces smoother than this are traced (a puddle is 0.02, the wet road and wet roofs 0.18 and more); a rougher
	// one keeps the screen's own reflection alone. 1 traces every surface under the roughness cutoff
	extern float gg_rt_mirror;
	struct SSRResources
	{
		mutable int frame = 0;
		PostProcessQuality quality = PostProcessQuality::Medium;
		wi::graphics::Texture texture_tile_minmax_roughness_horizontal;
		wi::graphics::Texture texture_tile_minmax_roughness;
		wi::graphics::Texture texture_depth_hierarchy;
		wi::graphics::Texture texture_rayIndirectSpecular;
		wi::graphics::Texture texture_rayDirectionPDF;
		wi::graphics::Texture texture_rayLengths;
		wi::graphics::Texture texture_resolve;
		wi::graphics::Texture texture_resolve_variance;
		wi::graphics::Texture texture_resolve_reprojectionDepth;
		wi::graphics::Texture texture_temporal[2];
		wi::graphics::Texture texture_temporal_variance[2];
		wi::graphics::GPUBuffer buffer_tile_tracing_statistics;
		wi::graphics::GPUBuffer buffer_tiles_tracing_earlyexit;
		wi::graphics::GPUBuffer buffer_tiles_tracing_cheap;
		wi::graphics::GPUBuffer buffer_tiles_tracing_expensive;
	};
	void CreateSSRResources(SSRResources& res, XMUINT2 resolution, PostProcessQuality quality = PostProcessQuality::Medium);
	void Postprocess_SSR(
		const SSRResources& res,
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float roughnessCutoff = 0.6f,
		bool gg_rays_only = false
	);
	struct RTShadowResources
	{
		wi::graphics::Texture raytraced;
		wi::graphics::Texture temporal[2];
		wi::graphics::Texture normals;

		mutable int frame = 0;
		wi::graphics::GPUBuffer tiles;
		wi::graphics::GPUBuffer metadata;
		wi::graphics::Texture scratch[4][2];
		wi::graphics::Texture moments[4][2];
		wi::graphics::Texture denoised;
	};
	void CreateRTShadowResources(RTShadowResources& res, XMUINT2 resolution);
	void Postprocess_RTShadow(
		const RTShadowResources& res,
		const wi::scene::Scene& scene,
		const wi::graphics::GPUBuffer& entityTiles_Opaque,
		const wi::graphics::Texture& lineardepth,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd
	);
	struct ScreenSpaceShadowResources
	{
		wi::graphics::Texture lowres;
	};
	void CreateScreenSpaceShadowResources(ScreenSpaceShadowResources& res, XMUINT2 resolution);
	void Postprocess_ScreenSpaceShadow(
		const ScreenSpaceShadowResources& res,
		const wi::graphics::GPUBuffer& entityTiles_Opaque,
		const wi::graphics::Texture& lineardepth,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float range = 1,
		uint32_t samplecount = 16
	);
	void Postprocess_LightShafts(
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		const XMFLOAT2& center,
		float strength = 0.1f
	);
	// GG (#314): the focus blur (Lua SetFocusBlur): depth is where the focus is looked for (without the first person gun), scale the blur's
	// radius in pixels a unit of inverse distance, nearsharp what all stays sharp nearer than, distance a focus given (0 finds it),
	// ease the share of the way to it taken this frame, first the first frame of it
	struct GGFocusBlur
	{
		const wi::graphics::Texture* depth = nullptr;
		float scale = 0;
		float nearsharp = 100;
		float distance = 0;
		float ease = 1;
		bool first = false;
	};
	struct DepthOfFieldResources
	{
		wi::graphics::Texture texture_tilemax_horizontal;
		wi::graphics::Texture texture_tilemin_horizontal;
		wi::graphics::Texture texture_tilemax;
		wi::graphics::Texture texture_tilemin;
		wi::graphics::Texture texture_neighborhoodmax;
		wi::graphics::Texture texture_presort;
		wi::graphics::Texture texture_prefilter;
		wi::graphics::Texture texture_main;
		wi::graphics::Texture texture_postfilter;
		wi::graphics::Texture texture_alpha1;
		wi::graphics::Texture texture_alpha2;
		wi::graphics::GPUBuffer buffer_tile_statistics;
		wi::graphics::GPUBuffer buffer_tiles_earlyexit;
		wi::graphics::GPUBuffer buffer_tiles_cheap;
		wi::graphics::GPUBuffer buffer_tiles_expensive;

		bool IsValid() const { return texture_tilemax_horizontal.IsValid(); }
		wi::graphics::GPUBuffer gg_focus; // GG (#314): what the focus blur is focused on, kept from frame to frame
	};
	void CreateDepthOfFieldResources(DepthOfFieldResources& res, XMUINT2 resolution);
	void Postprocess_DepthOfField(
		const DepthOfFieldResources& res,
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float coc_scale = 10,
		float max_coc = 18,
		const GGFocusBlur* gg_focus = nullptr
	);
	void Postprocess_Outline(
		const wi::graphics::Texture& input,
		wi::graphics::CommandList cmd,
		float threshold = 0.1f,
		float thickness = 1.0f,
		const XMFLOAT4& color = XMFLOAT4(0, 0, 0, 1)
	);
	struct MotionBlurResources
	{
		wi::graphics::Texture texture_tilemin_horizontal;
		wi::graphics::Texture texture_tilemax_horizontal;
		wi::graphics::Texture texture_tilemax;
		wi::graphics::Texture texture_tilemin;
		wi::graphics::Texture texture_neighborhoodmax;
		wi::graphics::GPUBuffer buffer_tile_statistics;
		wi::graphics::GPUBuffer buffer_tiles_earlyexit;
		wi::graphics::GPUBuffer buffer_tiles_cheap;
		wi::graphics::GPUBuffer buffer_tiles_expensive;

		bool IsValid() const { return texture_tilemax_horizontal.IsValid(); }
	};
	void CreateMotionBlurResources(MotionBlurResources& res, XMUINT2 resolution);
	void Postprocess_MotionBlur(
		float dt, // delta time in seconds
		const MotionBlurResources& res,
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float strength = 100.0f,
		bool gg_objects = false, // GG (#338): only what moves by itself, not what the camera's move does
		const wi::graphics::Texture* gg_noweapon = nullptr // and the linear depth without the first person gun, which then stays sharp
	);
	struct AerialPerspectiveResources
	{
		wi::graphics::Texture texture_output;
	};
	void CreateAerialPerspectiveResources(AerialPerspectiveResources& res, XMUINT2 resolution);
	void Postprocess_AerialPerspective(
		const AerialPerspectiveResources& res,
		wi::graphics::CommandList cmd
	);
	struct VolumetricCloudResources
	{
		mutable int frame = -1;
		XMUINT2 final_resolution = {};
		wi::graphics::Texture texture_cloudRender;
		wi::graphics::Texture texture_cloudDepth;
		wi::graphics::Texture texture_reproject[2];
		wi::graphics::Texture texture_reproject_depth[2];
		wi::graphics::Texture texture_reproject_additional[2];
		wi::graphics::Texture texture_cloudMask;

		void ResetFrame() const { frame = -1; }
		void AdvanceFrame() const { frame++; }
		int GetTemporalOutputIndex() const { return frame % 2; }
		int GetTemporalInputIndex() const { return 1 - GetTemporalOutputIndex(); }
	};
	void CreateVolumetricCloudResources(VolumetricCloudResources& res, XMUINT2 resolution);
	void Postprocess_VolumetricClouds(
		const VolumetricCloudResources& res,
		wi::graphics::CommandList cmd,
		const wi::scene::CameraComponent& camera,
		const wi::scene::CameraComponent& camera_previous,
		const wi::scene::CameraComponent& camera_reflection,
		const bool jitterEnabled,
		const wi::graphics::Texture* weatherMapFirst = nullptr,
		const wi::graphics::Texture* weatherMapSecond = nullptr
	);
	void Postprocess_VolumetricClouds_Upsample(
		const VolumetricCloudResources& res,
		wi::graphics::CommandList cmd
	);
	void Postprocess_FXAA(
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd
	);
	struct TemporalAAResources
	{
		mutable int frame = 0;
		wi::graphics::Texture texture_temporal[2];

		bool IsValid() const { return texture_temporal[0].IsValid(); }
		const wi::graphics::Texture* GetCurrent() const { return &texture_temporal[frame % arraysize(texture_temporal)]; }
		const wi::graphics::Texture* GetHistory() const { return &texture_temporal[(frame + 1) % arraysize(texture_temporal)]; }
	};
	void CreateTemporalAAResources(TemporalAAResources& res, XMUINT2 resolution);
	void Postprocess_TemporalAA(
		const TemporalAAResources& res,
		const wi::graphics::Texture& input,
		wi::graphics::CommandList cmd
	);
	void Postprocess_Sharpen(
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float amount = 1.0f
	);
	// GG: rain on the lens, drawn after the tone map (lensrainCS.hlsl): params0 amount, drop size, flow x and y; params1
	// slide, refraction, fog, time; the fog reads the image blurred a little (blurNear) and much (blurFar)
	// GG: the white screen probe (gg_hdrprobeCS.hlsl, 2026-11-07): slots 0 the lit scene with the transparents, 1 the TAA's
	// picture, 2 the bloom, 3 what the tone map reads, 4 the lit scene after the opaque pass alone, 5 the shadow atlas (its
	// depths), 6 the screen-space GI's result, 7 the scene copy it reads (the frame before's); each slot's NaN, infinite and
	// negative pixel counts and its brightest finite value, with the eye adaption's exposure and adapted luminance, read
	// back GetBufferCount() frames later
	// 8: the screen-space reflections' result (rtSSR); 9-12 its ray trace, spatial resolve, temporal output and ray
	// directions
	static constexpr int GG_HDRPROBE_SLOTS = 13;
	struct GGHdrProbeResult
	{
		bool valid = false;
		uint64_t frame = 0;
		uint32_t nan[GG_HDRPROBE_SLOTS] = {};
		uint32_t inf[GG_HDRPROBE_SLOTS] = {};
		uint32_t neg[GG_HDRPROBE_SLOTS] = {};
		float brightest[GG_HDRPROBE_SLOTS] = {};
		float exposure = 0;
		float luminance = 0;
	};
	extern bool gg_hdr_probe_enabled;
	// GG: the volumetric lights (half resolution) averaged over frames before they are laid on the scene, so FSR 3.1's jitter
	// doesn't make them shimmer on depth edges (on by default; the history's share, 0.9). current: this frame's, history: the
	// last frame's average, output: this frame's average
	extern bool gg_volumetric_temporal;
	extern float gg_volumetric_temporal_blend;
	extern float gg_volumetric_upsample_share;
	// GG: with nothing averaging the volumetric target (no jitter: FSR and the TAA off) it is blurred by depth before it is laid
	// on the scene: the city glow's still dither showed as a fixed crosshatch through the lit fog, doubled by the upsample
	// (2, the wide kernel, by default; 1 the narrow one, 0 off; the depth difference in world units past which a sample is left out, 2000)
	extern int gg_volumetric_unaveraged_blur;
	extern float gg_volumetric_unaveraged_blur_depth;
	extern bool gg_fsr_prealpha_after_shafts;
	// GG: FSR's opaque-only copy taken after the transparent meshes, so their blended parts (a lamp's lens) aren't reactive
	// (#282; off by default)
	extern bool gg_fsr_prealpha_after_meshes;
	extern bool gg_volumetric_before_fsr_reactive;
	extern bool gg_volumetric_after_upscale;
	extern bool gg_volumetric_after_upscale_depth;
	extern bool gg_volumetric_after_upscale_temporal;
	// GG: something of GameGuru's draws into the volumetric lights' target this frame (RenderPath3D's customDraw_Volumetrics:
	// the city's glow in the fog), so the pass runs and is added to the picture with no volumetric light in view
	extern bool gg_volumetric_extra;
	// GG: that draw worked out in a grid of its own and laid over the scene at each pixel's depth (customDraw_VolumetricsGrid),
	// not in the volumetric lights' target
	extern bool gg_volumetric_extra_grid;
	// GG: that draw in a target of its own, added before FSR's opaque-only copy, when the beams are added after it
	extern bool gg_volumetric_extra_own_target;
	// GG: the sun's volumetric light in the own target, added before FSR's opaque-only copy (#263); the light types
	// DrawVolumeLights leaves out (1 << type)
	extern bool gg_sun_volumetric_own;
	extern uint32_t gg_volumelights_skip;
	// GG (#263): the froxel fog (wiRenderer.cpp, GG_FroxelFog): the switch, what it takes the place of, the sun forced on, the
	// haze's height thinning, its density, the sun's boost's share, the phase, the strength, the albedo, the grid's near edge
	// and range, the tail past it, the fog's own share, shadow taps, the density drawn as grey
	extern bool gg_froxel_fog;
	extern bool gg_froxel_replace_shafts;
	extern bool gg_froxel_force_sun;
	extern bool gg_froxel_height_medium;
	extern bool gg_froxel_haze_ease;
	// GG (#311): the characters' soft shadows: their bones for the frame, nearest first, a pair of joints a capsule (radius 0 none)
	struct GGCapsuleCharacter
	{
		struct Bone { wi::ecs::Entity a = wi::ecs::INVALID_ENTITY, b = wi::ecs::INVALID_ENTITY; float radius = 0; } bones[GG_CAPSULE_BONES];
	};
	extern bool gg_capsules;
	extern float gg_capsules_strength, gg_capsules_reach, gg_capsules_distance, gg_capsules_lean, gg_capsules_angle;
	extern uint32_t gg_capsules_drawn;
	extern wi::vector<GGCapsuleCharacter> gg_capsule_characters;
	void GG_CapsuleShadowPrepare(const wi::scene::Scene& scene, const wi::scene::CameraComponent& camera);
	void GG_CapsuleShadow(const wi::graphics::Texture& ao, wi::graphics::CommandList cmd);
	extern bool gg_rooms; // GG (#310): the rooms behind the windows
	extern float gg_rooms_light, gg_rooms_day;
	// GG (#237): how deep a pavement's or Fill Block's joints lie under its stones within a few metres of the eye, world units, times its own
	// relief (0 flat, as before)
	extern float gg_pave_depth;
	extern float gg_ground_relief;	// and the ground's relief, times its height pictures' own (0 flat)
	extern wi::Resource gg_rooms_picture;
	extern wi::graphics::GPUBuffer gg_rooms_furniture;	// GG (#326): the solid things in the rooms, and how near a window must be for them (units a pixel, 0 none)
	extern float gg_rooms_furniture_near;
	extern float gg_sun_horizon_ease;
	extern bool gg_rain_tops_own;
	// GG: the wet patches (Lua SetWetPatch): water spilt on dry ground, each wet as the rain has it. amount 0 none
	struct GGWetPatch
	{
		XMFLOAT3 pos = XMFLOAT3(0, 0, 0);
		float radius = 0;
		float amount = 0;
		float height = 40;
		float drops = 0;
	};
	extern GGWetPatch gg_wet_patches[8];
	bool GG_WetPatchAny();
	// a patch reaches into this square of the ground (the terrain chunk's middle and half its side)
	bool GG_WetPatchNear(float x, float z, float half);
	extern float gg_froxel_medium, gg_froxel_boost_scale, gg_froxel_g, gg_froxel_intensity, gg_froxel_albedo, gg_froxel_near, gg_froxel_range, gg_froxel_tail, gg_froxel_fog_scale;
	extern uint32_t gg_froxel_taps, gg_froxel_debug;
	extern bool gg_froxel_temporal; // stage 3a: jittered samples blended with the last frame's grid (the new frame's share, the cut)
	extern float gg_froxel_blend, gg_froxel_cut;
	// stage 2: the point and spot lights in the grid (at most max_lights, nearest first), lights with a beam taken from their
	// beam (take_beams; else left to it unless its reach meets a volume), the lights scattering from the fog and haze too (lights_fog; else from the volumes
	// alone), their share against the sun's, the volumes' share of the sky's ambient
	extern bool gg_froxel_lights, gg_froxel_take_beams, gg_froxel_lights_fog;
	extern uint32_t gg_froxel_max_lights;
	extern float gg_froxel_light_boost, gg_froxel_ambient;
	// a local fog volume (#263 stage 2, Lua AddFogVolume): an ellipsoid of density per 1,000 units at its middle, thinning
	// over its soft share to its edge; height 0 a sphere; its tint, its share of the sky's ambient; gone life_ms after it
	// was added, faded over fade_ms (life 0 stays)
	struct GGFroxelVolumeDesc
	{
		XMFLOAT3 position = XMFLOAT3(0, 0, 0);
		float radius = 500.0f;
		float height = 0.0f;
		float density = 1.0f;
		XMFLOAT3 tint = XMFLOAT3(1, 1, 1);
		float soft = 0.5f;
		float ambient = 1.0f;
		float billow = 0.6f;	// the share of its density broken into drifting billows (0 smooth)
		float life_ms = 0.0f;
		float fade_ms = 0.0f;
	};
	// GG: the half resolution particles tested against each 2x2 block's nearest depth, so a thin wire in front keeps them behind it
	extern bool gg_particle_half_nearest;
	// GG: the lamps' beams (half resolution) marched to the same pixel's depth as the composite judges them by, not the nearest
	// of the four
	extern bool gg_beam_depth_matched;
	// GG (#81): the grass's and GameGuru's trees' sway phases, added up frame by frame (1, default) or time x speed as before
	// (0); GameGuru sets its trees' sway speed and reads their phases for its tree constants
	extern int gg_sway_phase_accum;
	extern float gg_tree_sway_speed;
	extern float gg_tree_sway_phase;
	extern float gg_tree_sway_phase_prev;
	extern float gg_grass_sway_phase;
	extern float gg_grass_sway_phase_prev;
	// GG: a spot light's beam drawn into a cone mesh wide enough for its angle (on by default): Wicked's scale covers half
	// angles to 45 degrees, and a wider beam was cut along the mesh's sides in straight lines from its tip
	extern bool gg_volumetric_cone_fit;
	// GG: RenderPath3D's customDraw_Unjittered (the distant lights) drawn without the camera's jitter after the TAA or FSR, out of
	// their history (on by default); and where this frame's draw goes, for the transparent hook to leave it out: 0 in the
	// transparent pass as before, 1 with the particles drawn apart for the TAA, 2 on FSR's upscaled picture
	extern bool gg_dots_after_upscale;
	extern int gg_dots_route_this_frame;
	// GG: the volumetric lights' history share scaled by the camera's motion this frame (set by RenderPath3D): full when still,
	// down to gg_volumetric_motion_floor at gg_volumetric_motion_move units or gg_volumetric_motion_turn degrees a frame
	extern float gg_volumetric_temporal_share_frame, gg_volumetric_motion_move, gg_volumetric_motion_turn, gg_volumetric_motion_floor;
	// GG: the AO averaged over frames by the motion vectors on a jittered frame, at this share of the history (harness SET_AOTEMPORAL)
	extern bool gg_ao_temporal;
	extern float gg_ao_temporal_blend;
	// GG: the frame averaging pass itself, at a given share of the history (GG_VolumetricTemporal is it with the shafts' share)
	// GG: the height map of the level's tops (#284) from GameGuru: mips levels of size >> mip squared, 16-bit, a texel's height
	// hmin + value / 65535 * hrange, the map's corner at x0, z0, each level 0 texel texel units wide; Clear lets it go
	void GG_SkyMap_Set(const uint16_t* const* levels, uint32_t size, uint32_t mips, float x0, float z0, float texel, float hmin, float hrange, uint32_t channels = 1);
	// GG: a rectangle of the sky map made again (#284, a building brought down): levels as GG_SkyMap_Set's (the whole arrays), the
	// level 0 texels x0..x1, z0..z1 inclusive; each mip's rectangle over them is copied in at the next sky visibility pass
	// GG: where a world point falls in the sun's cascades as last drawn and what stands between it and the sun (SUNSHADOW_AT)
	void GG_SunShadowAt(float x, float y, float z, char* out, size_t size);
	bool GG_SaveShadowAtlas(const char* path);
	void GG_SkyMap_UpdateRegion(const uint16_t* const* levels, uint32_t mips, uint32_t x0, uint32_t z0, uint32_t x1, uint32_t z1);
	void GG_SkyMap_Clear();
	bool GG_SkyMap_Ready();
	// GG: the sky map's descriptor (-1 none) and its placing (GG_SkyMap_Set's x0, z0, 1 / width, mips; lowest height, range, texel),
	// for the water's cover (gg_ocean_cover)
	int GG_SkyMap_Descriptor(XMFLOAT4* at, XMFLOAT4* height);
	// GG: the share of the sky seen worked out at half resolution and multiplied into the AO (after it, before its temporal pass)
	void GG_SkyVisibility(const wi::graphics::Texture& ao, const wi::graphics::Texture& lineardepth, wi::graphics::CommandList cmd, bool noWeapon = false);
	void GG_LightView_Screen(const wi::graphics::Texture& output, const wi::graphics::Texture* ao, const wi::graphics::Texture* ssgi, const wi::graphics::Texture* ssr, wi::graphics::CommandList cmd);
	void GG_TemporalFilter(const wi::graphics::Texture& current, const wi::graphics::Texture& history, const wi::graphics::Texture& output, bool historyValid, float share, wi::graphics::CommandList cmd); // GG: and that composite averaged over frames on the upscaled picture // GG: the after-FSR composite weighted by depth (false: a plain blend, steady under the jitter) // GG: with FSR, the volumetric lights and light shafts added to its output, outside its history // GG: FSR's opaque-only copy taken after the volumetric lights and light shafts // GG: the shafts' composite: a sample kept within this share of the pixel's depth (0: Wicked's one unit)
	void GG_VolumetricTemporal(const wi::graphics::Texture& current, const wi::graphics::Texture& history, const wi::graphics::Texture& output, bool historyValid, wi::graphics::CommandList cmd);
	// GG (#263): the froxel fog: this frame's decision on the main thread before the lists (true when it draws), the decision,
	// the grid made and lit (in the transparents' list, before the shafts), laid over the scene (in RenderTransparents), its
	// textures let go, and the grid and whether it drew (the harness)
	bool GG_FroxelFogPrepare(const Visibility& vis);
	// GG (#263 stage 2b): the integrated grid's descriptor and mapping in the frame constants, for particles and transparents
	extern bool gg_froxel_transparents;
	// GG (#263): the grid laid over the scene through a cubic B-spline across its columns (true), or one linear tap
	extern bool gg_froxel_smooth;
	void GG_FroxelFogFrameCB(FrameCB& frameCB, XMUINT2 resolution);
	bool GG_FroxelFogActive();
	void GG_FroxelFog(XMUINT2 resolution, wi::graphics::CommandList cmd);
	void GG_FroxelFogApply(XMUINT2 resolution, wi::graphics::CommandList cmd);
	void GG_FroxelFogRelease();
	void GG_FroxelFogGrid(uint32_t* xyz, bool& drawn);
	// stage 2: the sun taken this frame (the shafts' and the sun's volumetric light's gates), a light taken from its beam (by
	// its index in the scene's lights), this frame's counts; the volumes (id over 0; 0 when the store is full)
	bool GG_FroxelFogSunTaken();
	bool GG_FroxelFogTakesLight(uint32_t lightIndex);
	void GG_FroxelFogStats(uint32_t& lights, uint32_t& volumes, uint32_t& taken);
	int GG_FroxelVolumeAdd(const GGFroxelVolumeDesc& desc);
	bool GG_FroxelVolumeGet(int id, GGFroxelVolumeDesc& desc);
	bool GG_FroxelVolumeSet(int id, const GGFroxelVolumeDesc& desc);
	bool GG_FroxelVolumeRemove(int id);
	void GG_FroxelVolumeClear();
	uint32_t GG_FroxelVolumeCount();
	void GG_HdrProbe_Begin(wi::graphics::CommandList cmd);
	void GG_HdrProbe_Texture(const wi::graphics::Texture& input, int slot, wi::graphics::CommandList cmd, uint32_t stride = 1);
	void GG_HdrProbe_End(const wi::graphics::GPUBuffer* luminance, wi::graphics::CommandList cmd);
	void GG_HdrProbe_ShadowAtlas(int slot, wi::graphics::CommandList cmd);
	bool GG_HdrProbe_Read(GGHdrProbeResult& out);
	// GG: the particles drawn apart (full: the full resolution ones, half: the half resolution ones, either may be null) laid
	// over the input, the temporal AA's resolved picture (ggparticlecompositeCS.hlsl)
	void Postprocess_GGParticleComposite(
		const wi::graphics::Texture& input,
		const wi::graphics::Texture* full,
		const wi::graphics::Texture* half,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd
	);
	void Postprocess_LensRain(
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& blurNear,
		const wi::graphics::Texture& blurFar,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		const XMFLOAT4& params0,
		const XMFLOAT4& params1
	);
	void Postprocess_CRT(
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float flicker_amount = 0,
		float flicker_timer = 0,
		bool srgb = true // if true, then srgb->linear->crt filter->srgb conversion will be done
	);
	enum class Tonemap
	{
		Reinhard,
		ACES,
		ACES_CURVE, // GG: the ACES curve on each channel without its colour matrices, as DX11's Wicked draws GameGuru's picture
	};
	void Postprocess_Tonemap(
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float exposure,
		float brightness,
		float contrast,
		float saturation,
		bool dither,
		const wi::graphics::Texture* texture_colorgradinglut = nullptr,
		const wi::graphics::Texture* texture_distortion = nullptr,
		const wi::graphics::GPUBuffer* buffer_luminance = nullptr,
		const wi::graphics::Texture* texture_bloom = nullptr,
		wi::graphics::ColorSpace display_colorspace = wi::graphics::ColorSpace::SRGB,
		Tonemap tonemap = Tonemap::Reinhard,
		const wi::graphics::Texture* texture_distortion_overlay = nullptr,
		float hdr_calibration = 1,
		float bloom_radius = 0 // how much of the bloom's two widest mips is added, 0-2 (0 none), in the flags word
	);
	void Postprocess_FSR(
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& temp,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float sharpness = 1.0f
	);
	struct FSR2Resources
	{
		struct Fsr2Constants
		{
			int32_t   renderSize[2];
			int32_t   displaySize[2];
			uint32_t  lumaMipDimensions[2];
			uint32_t  lumaMipLevelToUse;
			uint32_t  frameIndex;
			float     displaySizeRcp[2];
			float     jitterOffset[2];
			float     deviceToViewDepth[4];
			float     depthClipUVScale[2];
			float     postLockStatusUVScale[2];
			float     reactiveMaskDimRcp[2];
			float     motionVectorScale[2];
			float     downscaleFactor[2];
			float     preExposure;
			float     tanHalfFOV;
			float     motionVectorJitterCancellation[2];
			float     jitterPhaseCount;
			float     lockInitialLifetime;
			float     lockTickDelta;
			float     deltaTime;
			float     dynamicResChangeFactor;
			float     lumaMipRcp;
		};
		mutable Fsr2Constants fsr2_constants = {};
		wi::graphics::Texture adjusted_color;
		wi::graphics::Texture luminance_current;
		wi::graphics::Texture luminance_history;
		wi::graphics::Texture exposure;
		wi::graphics::Texture previous_depth;
		wi::graphics::Texture dilated_depth;
		wi::graphics::Texture dilated_motion;
		wi::graphics::Texture dilated_reactive;
		wi::graphics::Texture disocclusion_mask;
		wi::graphics::Texture lock_status[2];
		wi::graphics::Texture reactive_mask;
		wi::graphics::Texture lanczos_lut;
		wi::graphics::Texture maximum_bias_lut;
		wi::graphics::Texture spd_global_atomic;
		wi::graphics::Texture output_internal[2];

		bool IsValid() const { return adjusted_color.IsValid(); }

		XMFLOAT2 GetJitter() const;
	};
	void CreateFSR2Resources(FSR2Resources& res, XMUINT2 render_resolution, XMUINT2 presentation_resolution);
	void Postprocess_FSR2(
		const FSR2Resources& res,
		const wi::scene::CameraComponent& camera,
		const wi::graphics::Texture& input_pre_alpha,
		const wi::graphics::Texture& input_post_alpha,
		const wi::graphics::Texture& input_depth,
		const wi::graphics::Texture& input_velocity,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float dt, // delta time in seconds
		float sharpness = 0.5f
	);
	void Postprocess_Chromatic_Aberration(
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float amount = 1.0f
	);
	void Postprocess_Upsample_Bilateral(
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& lineardepth,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		bool is_pixelshader = false,
		float threshold = 1.0f,
		bool gg_mip_from_depth = false // GG: the low resolution depth's mip by lineardepth against input (output can be another size)
	);
	void Postprocess_Downsample4x(
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		bool hdrToSRGB = false
	);
	void Postprocess_Lineardepth(
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd
	);
	void Postprocess_NormalsFromDepth(
		const wi::graphics::Texture& depthbuffer,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd
	);
	// GG (#316): the view under water (underwaterCS): the sun's shafts, the lens's wobble, the waterline's width (each 0 off, 1 as
	// made) and the water's light by the time of day and the depth (0 the fog's colour unlit, as before)
	extern float gg_underwater_shafts;
	extern float gg_underwater_wobble;
	extern float gg_underwater_line;
	extern float gg_underwater_light;
	void Postprocess_Underwater(
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		bool gg_opaque_ceiling = false   // GGMAX 3.120: GG stand-in ceiling fogs by the plane distance
	);
	struct MeshBlendResources
	{
		wi::graphics::Texture mask;
		wi::graphics::Texture tmp;
		wi::graphics::Texture expand[2];

		bool IsValid() const { return mask.IsValid(); }
	};
	void CreateMeshBlendResources(MeshBlendResources& res, XMUINT2 resolution);
	void PostProcess_MeshBlend_EdgeProcess( // this part can be run on async compute, it doesn't need color buffer, only the primID
		const MeshBlendResources& res,
		wi::graphics::CommandList cmd,
		const XMFLOAT4& gg_part = XMFLOAT4(0, 0, 1, 1) // GG (#312): Visibility::gg_mesh_blend_part
	);
	void PostProcess_MeshBlend_Resolve( // this part can only be run on gfx queue, it will use renderpass internally (to support MSAA)
		const MeshBlendResources& res,
		const wi::graphics::Texture& output,
		const wi::graphics::RenderPassImage* renderpass_images,
		uint32_t renderpass_image_count,
		wi::graphics::CommandList cmd,
		const XMFLOAT4& gg_part = XMFLOAT4(0, 0, 1, 1)
	);
	extern float gg_mesh_blend_distance; // GG (#312): how far from the eye objects are blended into each other, faded out over its last quarter
	void Postprocess_Custom(
		const wi::graphics::Shader& computeshader,
		const wi::graphics::Texture& input,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		const XMFLOAT4& params0 = XMFLOAT4(0, 0, 0, 0),
		const XMFLOAT4& params1 = XMFLOAT4(0, 0, 0, 0),
		const char* debug_name = "Postprocess_Custom"
	);

	void YUV_to_RGB(
		const wi::graphics::Texture& input,
		int input_subresource_luminance,
		int input_subresource_chrominance,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd
	);

	// This performs copies from separate depth and stencil shader resource textures
	//	into hardware depthStencil buffer that supports depth/stencil testing
	//	This is only supported by QUEUE_GRAPHICS!
	//	stencil_bits_to_copy : bitmask can be specified to mask out stencil bits that will be copied
	//	depthstencil_already_cleared : if false, it will be fully cleared if required; if true, it will be left intact
	void CopyDepthStencil(
		const wi::graphics::Texture* input_depth,
		const wi::graphics::Texture* input_stencil,
		const wi::graphics::Texture& output_depth_stencil,
		wi::graphics::CommandList cmd,
		uint8_t stencil_bits_to_copy = 0xFF,
		bool depthstencil_already_cleared = false
	);

	// The input texture mask is scaled into the stencil of the current render pass with the specified viewport
	void ScaleStencilMask(
		const wi::graphics::Viewport& vp,
		const wi::graphics::Texture& input,
		wi::graphics::CommandList cmd
	);

	// Extract stencil from a depth stencil texture into a R8_UINT format texture
	void ExtractStencil(
		const wi::graphics::Texture& input_depthstencil,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd
	);

	// Render the scene with ray tracing
	void RayTraceScene(
		const wi::scene::Scene& scene,
		const wi::graphics::Texture& output,
		int accumulation_sample,
		wi::graphics::CommandList cmd,
		const wi::graphics::Texture* output_albedo = nullptr,
		const wi::graphics::Texture* output_normal = nullptr,
		const wi::graphics::Texture* output_depth = nullptr,
		const wi::graphics::Texture* output_stencil = nullptr,
		const wi::graphics::Texture* output_depth_stencil = nullptr,
		const wi::graphics::Texture* output_primitiveID = nullptr
	);
	// Render the scene BVH with ray tracing to the screen
	void RayTraceSceneBVH(const wi::scene::Scene& scene, wi::graphics::CommandList cmd);

	// Render occluders against a depth buffer
	void OcclusionCulling_Reset(const Visibility& vis, wi::graphics::CommandList cmd);
	// GG: gg_parts picks the queries recorded: 1 the objects', 2 the lights', 4 the ocean's (all by default)
	void OcclusionCulling_Render(const wi::scene::CameraComponent& camera, const Visibility& vis, wi::graphics::CommandList cmd, uint32_t gg_parts = ~0u);
	// GG: with a multisampled main depth, the objects' occlusion boxes tested against a single-sample depth instead
	// (gg_occlusion_single_sample, wiRenderPath3D): the lights' and ocean's queries stay on the prepass list, the lights'
	// resolved there one by one (the shadow maps' predication reads them); later, once the visibility pass has resolved
	// the frame's depth, each 2x2 block's farthest goes into depth_1x (half resolution), the objects' boxes are drawn
	// against it and every query resolved
	extern int gg_occlusion_single_sample;
	void GG_OcclusionCulling_ResolveLights(const Visibility& vis, wi::graphics::CommandList cmd);
	void GG_OcclusionCulling_ObjectsSingleSample(const wi::scene::CameraComponent& camera, const Visibility& vis, const wi::graphics::Texture& resolved_depth,
		const wi::graphics::Texture& depth_1x, wi::graphics::CommandList cmd);
	// GG: predicationResolved - GG_OcclusionCulling_ResolveLights already resolved into the predication buffer this frame and left
	// it in the PREDICATION state, so it is moved back to COPY_DST first
	void OcclusionCulling_Resolve(const Visibility& vis, wi::graphics::CommandList cmd, bool predicationResolved = false);
	// GG: whether GG_OcclusionCulling_ResolveLights resolves anything for this visibility (so the predication buffer leaves it in
	// the PREDICATION state)
	bool GG_OcclusionCulling_LightsResolve(const Visibility& vis);

	void ComputeReprojectedDepthPyramid(
		const wi::graphics::Texture& input_depth,
		const wi::graphics::Texture& input_velocity,
		const wi::graphics::Texture& output_depth_pyramid,
		wi::graphics::CommandList cmd
	);

	enum MIPGENFILTER
	{
		MIPGENFILTER_POINT,
		MIPGENFILTER_LINEAR,
		MIPGENFILTER_GAUSSIAN,
	};
	struct MIPGEN_OPTIONS
	{
		int arrayIndex = -1;
		const wi::graphics::Texture* gaussian_temp = nullptr;
		bool preserve_coverage = false;
		bool wide_gauss = false;
		bool gg_black_edge = false;	// GG: see Postprocess_Blur_Gaussian
	};
	void GenerateMipChain(const wi::graphics::Texture& texture, MIPGENFILTER filter, wi::graphics::CommandList cmd, const MIPGEN_OPTIONS& options = {});

	// Compress a texture into Block Compressed format
	//	texture_src	: source uncompressed texture
	//	texture_bc	: destination comporessed texture, must be a supported BC format (BC1/BC3/BC4/BC5/BC6H_UFLOAT)
	//	Currently this will handle simple Texture2D with mip levels, and additionally BC6H cubemap
	void BlockCompress(const wi::graphics::Texture& texture_src, const wi::graphics::Texture& texture_bc, wi::graphics::CommandList cmd, uint32_t dst_slice_offset = 0);

	enum BORDEREXPANDSTYLE
	{
		BORDEREXPAND_DISABLE,
		BORDEREXPAND_WRAP,
		BORDEREXPAND_CLAMP,
	};
	// Performs copy operation even between different texture formats
	//	NOTE: DstMIP can be specified as -1 to use main subresource, otherwise the subresource (>=0) must have been generated explicitly!
	//	Can also expand border region according to desired sampler func
	void CopyTexture2D(
		const wi::graphics::Texture& dst, int DstMIP, int DstX, int DstY,
		const wi::graphics::Texture& src, int SrcMIP, int SrcX, int SrcY,
		wi::graphics::CommandList cmd,
		BORDEREXPANDSTYLE borderExpand = BORDEREXPAND_DISABLE,
		bool srgb_convert = false
	);

	void DrawWaterRipples(const Visibility& vis, wi::graphics::CommandList cmd);


	void DrawWaveEffect(const XMFLOAT4& color, wi::graphics::CommandList cmd);



	// GGMAX 3.66: allow the shadow atlas to shrink ONCE, the next time the packer asks for at most
	// half of it. The allocation is otherwise grow-only, so one light-heavy level pins its size
	// (260 MB on the hub demos) for the rest of the process.
	// Call at a level load. It only sets a flag, so it is safe from anywhere and at any point in
	// the frame - the resize itself happens where every other atlas resize already happens.
	// ⚠ Do NOT "improve" this by releasing the atlas at the call site: the rebuild lands in the
	// same frame, before the incoming level's visuals are applied, and captures the OUTGOING
	// level's cascade resolution. Reasoning and the trace are at the definition.
	void GG_ArmShadowAtlasShrink();

	void SetShadowProps2D(int max_resolution);
	void SetShadowPropsCube(int max_resolution);
	// GGMAX 2.07: spot/rect shadow resolution knob (was riding SetShadowProps2D = the sun cascade res).
	void SetShadowPropsSpot(int max_resolution);
	// GG: cap local shadow casters per frame (revives iShadowSpotMax/iShadowPointMax). -1 uncapped, 0 off.
	// GGMAX 2.07: split per type — spot/rect casters compete against maxSpotShadows, point casters
	// against maxPointShadows (one shared pool fed by the point knob made the spot knob dead).
	void SetLocalShadowBudget(int maxSpotShadows, int maxPointShadows);
	void GetLocalShadowStats(int& granted, int& capped, int& rendered);
	// GGMAX BR-0006: full local-shadow atlas clears (every cached local shadow re-rendered) since startup
	uint32_t GetLocalShadowFullClearTotal();
	void GetLocalShadowRenderTotals(uint64_t& rendered, uint64_t& frames); // GG
	void SetShadowMoverLog(int on); // GG: count the moving objects that make local shadows re-render
	void SetShadowMoverThrottle(float nearUnits, int farEvery); // GG: far lights re-render for movers every farEvery frames
	void GetShadowMoverThrottle(float& nearUnits, int& farEvery);
	void SetShadowMoverExempt(int slot, const wi::ecs::Entity* entities, int count); // GG: objects left out of the far throttle (slots 0-4, count 0 clears)
	void GetShadowMoverExemptStats(uint32_t& objects, uint64_t& renders); // GG: the objects left out, and the far shadows re-rendered for them since startup
	uint32_t GetUploadMissedBlocks(); // GG: scene array blocks changed with no writer's mark (should stay 0)
	void GetShadowMovers(wi::vector<std::pair<wi::ecs::Entity, uint32_t>>& out);
	void SetShadowFadeSeconds(float seconds); // GG: a point or spot shadow fades in over this (0 none)
	void GetShadowFadeStats(float& seconds, uint32_t& started);
	int GetLocalShadowGranted(wi::ecs::Entity entity); // GG: 1 granted a local shadow in the last budget pass, 0 not, -1 no budget
	void SetLocalShadowStableSlots(int value); // GG: stable atlas slots for the local shadows (1) or the per-frame pack (0)
	void GetLocalShadowSlotStats(int& stable, uint32_t& newRenders, uint32_t& slotFails);
	// GG Phase 2: cache static local shadows (render once, reuse atlas texels until something changes).
	void SetLocalShadowCachingEnabled(bool value);
	bool GetLocalShadowCachingEnabled();
	void InvalidateLocalShadows();
	// GG: keep object shadows out of the far directional cascades (DX11 parity). On by default.
	void SetShadowFarCascadeCull(bool value);
	bool GetShadowFarCascadeCull();

	enum WIREFRAME_MODE
	{
		WIREFRAME_DISABLED = 0,
		WIREFRAME_ONLY = 1,
		WIREFRAME_OVERLAY = 2,
	};

	void SetWireRender(bool value);
	bool IsWireRender();
	void SetWireframeMode(WIREFRAME_MODE mode);
	WIREFRAME_MODE GetWireframeMode();
	void SetToDrawDebugBoneLines(bool param);
	bool GetToDrawDebugBoneLines();
	void SetToDrawDebugPartitionTree(bool param);
	bool GetToDrawDebugPartitionTree();
	bool GetToDrawDebugEnvProbes();
	void SetToDrawDebugEnvProbes(bool value);
	// GG: the sRGB output drawn as a 1/gamma power, as DX11's Wicked does (GameGuru's level gamma and fade-in); below 0
	// (the default) the sRGB curve
	void SetGamma(float value);
	float GetGamma();
	// GGMAX 2.75 (#155): scale for the debug env-probe mirror spheres (default 1 = stock unit
	// sphere). The game sets this so a picked probe marker shows a LARGE accurate preview of
	// the captured cube (the legacy %probe marker ball's own PBR shading is misleading).
	void SetDebugEnvProbeSphereScale(float value);
	// GGMAX 2.76 (#158): restrict the mirror spheres to the ONE probe near this point. Stock
	// draws a sphere for every probe in the scene, which was harmless at the unit scale but
	// grew every probe in the level the moment 2.75 made the spheres marker-sized. radius <= 0
	// restores the stock all-probes behaviour (used by the SET_DEBUGPROBES harness command).
	void SetDebugEnvProbeFocus(float x, float y, float z, float radius);
	// GGMAX 2.89 (#157): PROBE INSPECTION MODE. The debug env-probe sphere (cubeMapPS) is a RAW
	// MIRROR of a cube at a chosen mip — no Fresnel, no roughness, no parallax, no brightness
	// scaling. That is why a picked probe always previews clean while the %probe marker ball
	// (a dielectric PBR surface reading roughness*mipcount) looks black and shows circles.
	// This mode re-points that same trustworthy sphere so the two cubes can be compared like
	// for like, in one pose, on one ball:
	//   mode 0 = OFF, stock behaviour (sphere per probe / focused probe, always mip 0)
	//   mode 1 = draw ONE sphere showing the GLOBAL cube — probes[0].texture, which is exactly
	//            what the shaders read as GetScene().globalprobe (wiScene.cpp:1007)
	//   mode 2 = draw ONE sphere showing the LOCAL cube of the probe at that same spot
	// mip = the level cubeMapPS samples (0 = the unfiltered capture; >0 walks the filtered
	// chain, which is where the BRDF prefilter's artifacts live).
	// Placement: the focused probe if the game has focused one (a picked marker), otherwise
	// hovering in front of the camera so the mode works with no marker picked at all.
	void SetProbeView(int mode, float mip);
	int GetProbeViewMode();
	void SetToDrawDebugEmitters(bool param);
	bool GetToDrawDebugEmitters();
	void SetToDrawDebugForceFields(bool param);
	bool GetToDrawDebugForceFields();
	void SetToDrawDebugCameras(bool param);
	bool GetToDrawDebugCameras();
	void SetToDrawDebugColliders(bool param);
	bool GetToDrawDebugColliders();
	void SetToDrawDebugSprings(bool param);
	bool GetToDrawDebugSprings();
	bool GetToDrawGridHelper();
	void SetToDrawGridHelper(bool value);
	bool GetToDrawVoxelHelper();
	void SetToDrawVoxelHelper(bool value, int clipmap_level);
	void SetDebugLightCulling(bool enabled);
	bool GetDebugLightCulling();
	void SetAdvancedLightCulling(bool enabled);
	bool GetAdvancedLightCulling();
	void SetVariableRateShadingClassification(bool enabled);
	bool GetVariableRateShadingClassification();
	void SetVariableRateShadingClassificationDebug(bool enabled);
	bool GetVariableRateShadingClassificationDebug();
	void SetOcclusionCullingEnabled(bool enabled);
	bool GetOcclusionCullingEnabled();
	void SetTemporalAAEnabled(bool enabled);
	// GG: MSAO's rejection falloff (how fast it drops samples that occlude by too much to be reliable: the dark halo
	// round a near object in front of a far wall); 0, the default, takes 2 x the AO power as before
	void SetMSAORejectionFalloff(float value);
	float GetMSAORejectionFalloff();
	bool GetTemporalAAEnabled();
	void SetTemporalAADebugEnabled(bool enabled);
	bool GetTemporalAADebugEnabled();
	void SetFreezeCullingCameraEnabled(bool enabled);
	bool GetFreezeCullingCameraEnabled();
	void SetVXGIEnabled(bool enabled);
	bool GetVXGIEnabled();
	void SetVXGIReflectionsEnabled(bool enabled);
	bool GetVXGIReflectionsEnabled();
	void SetGameSpeed(float value);
	float GetGameSpeed();
	// GGMAX 1.67: triangles submitted to the main camera color pass (opaque+transparent,
	// once per subset) during the last completed frame — for the game's Performance HUD.
	uint64_t GG_GetMainCameraPolyCount();
	void SetShadowsEnabled(bool value);
	bool IsShadowsEnabled();
	//GGMAX delayed shadow cascades: directional cascades refresh at staggered
	//per-cascade rates (production DX11 parity); skipped cascades keep their
	//atlas contents + frozen matrices. Default off = stock behaviour.
	void SetDelayedShadowCascadesEnabled(bool value);
	bool GetDelayedShadowCascadesEnabled();
	// GG: the directional light's shadow cascades built from a rotation of their own (a light's rotation, world), so a
	// script can turn the sun's light every frame and its shadows in steps; unset, the light's own
	void SetSunShadowRotation(bool bSet, const XMFLOAT4& rotation);
	void InvalidateDelayedShadowCascades(); // force a full refresh (sun moved, cascade splits changed, level load)
	void SetDelayedShadowCascadeInterval(int frames); // GG: far-cascade (1..N) refresh period in frames — 2=default delayed shadows, 4="Laptop" (twice as aggressive); clamped >=2
	int GetDelayedShadowCascadeInterval();
	void SetRaytraceBounceCount(uint32_t bounces);
	uint32_t GetRaytraceBounceCount();
	void SetRaytraceDebugBVHVisualizerEnabled(bool value);
	bool GetRaytraceDebugBVHVisualizerEnabled();
	void SetRaytracedShadowsEnabled(bool value);
	bool GetRaytracedShadowsEnabled();
	void SetTessellationEnabled(bool value);
	bool GetTessellationEnabled();
	void SetDisableAlbedoMaps(bool value);
	bool IsDisableAlbedoMaps();
	void SetForceDiffuseLighting(bool value);
	bool IsForceDiffuseLighting();
	void SetDebugNormalVis(bool value);
	bool IsDebugNormalVis();
	void SetScreenSpaceShadowsEnabled(bool value);
	extern float gg_contact_thickness;	// GG (#309): the screen-space contact shadows' thickness of what casts and their bias, world units
	extern float gg_contact_bias;
	extern float gg_contact_gone;		// GG (#309): the distance they are gone by, world units

	// GG (#315): smoke's shadow on what the sun would light through it: how much of the light the thickest takes (0 off), and how far from the
	// camera the map reaches, world units; gg_smoke_drawn the emitters in it this frame
	extern float gg_smoke_strength;
	extern float gg_smoke_reach;
	extern uint32_t gg_smoke_drawn;
	void GG_SmokeShadow(const Visibility& vis, wi::graphics::CommandList cmd);
	// GG (#320): tracks and footprints pressed into the ground round the camera: a stamp's place in the world, the kinds and the rest as
	// ShaderInterop_Renderer.h has them. gg_tracks_minutes how long the deepest takes to fade
	struct GGTrackStamp
	{
		uint32_t kind = 0;
		XMFLOAT2 a = XMFLOAT2(0, 0), b = XMFLOAT2(0, 0);
		float half_width = 1, deep = 1, phase = 0;
		int id = 0;	// #343: whose rubber, so that a straight slide is kept as one
	};
	extern bool gg_tracks;
	extern float gg_tracks_relief;
	extern float gg_tracks_minutes;
	extern uint32_t gg_tracks_stamped;
	// #343: rubber is kept for gg_rubber_minutes and laid again where the camera comes back to it; how many pieces are
	extern float gg_rubber_minutes;
	uint32_t GG_RubberKept();
	void GG_TracksStamp(const GGTrackStamp& stamp);
	void GG_TracksClear();
	void GG_TracksUpdate(wi::graphics::CommandList cmd);
	// GG (#342): the garments on washing lines something is going through this frame (GG_GARMENT_MAX at most)
	void GG_SetGarments(const GGGarmentNet* garments, uint32_t count);
	// GG (#339): grass pressed down, from a to b (world x and z): deep 0 to 1 flat, up again in seconds, grow more each time it is stamped
	// while still held; way the direction it lies in, from +z toward +x, else out from the middle
	struct GGPressStamp
	{
		XMFLOAT2 a = XMFLOAT2(0, 0), b = XMFLOAT2(0, 0);
		float half_width = 10, deep = 1, seconds = 25, grow = 0, way = 0;
		bool has_way = false;
	};
	extern bool gg_press;
	extern uint32_t gg_press_stamped;
	void GG_PressStamp(const GGPressStamp& stamp);
	void GG_PressClear();
	float GG_PressLeft();
	void GG_PressUpdate(wi::graphics::CommandList cmd);
	void GG_ContactShadow(
		const wi::graphics::Texture& scenedepth,
		const wi::graphics::Texture& lineardepth,
		const wi::graphics::Texture& output,
		wi::graphics::CommandList cmd,
		float range,
		uint32_t samplecount
	);
	bool GetScreenSpaceShadowsEnabled();
	void SetSurfelGIEnabled(bool value);
	bool GetSurfelGIEnabled();
	void SetSurfelGIDebugEnabled(SURFEL_DEBUG value);
	SURFEL_DEBUG GetSurfelGIDebugEnabled();
	void SetDDGIEnabled(bool value);
	bool GetDDGIEnabled();
	void SetDDGIDebugEnabled(bool value);
	bool GetDDGIDebugEnabled();
	void SetDDGIRayCount(uint32_t value);
	uint32_t GetDDGIRayCount();
	void SetDDGIBlendSpeed(float value);
	float GetDDGIBlendSpeed();
	void SetGIBoost(float value);
	float GetGIBoost();
	void SetMeshShaderAllowed(bool value);
	bool IsMeshShaderAllowed();
	void SetMeshletOcclusionCullingEnabled(bool value);
	bool IsMeshletOcclusionCullingEnabled();
	void Workaround( const int bug, wi::graphics::CommandList cmd);
	void SetCapsuleShadowEnabled(bool value);
	bool IsCapsuleShadowEnabled();
	void SetCapsuleShadowAngle(float value); // cone angle in radians
	float GetCapsuleShadowAngle();
	void SetCapsuleShadowFade(float value);
	float GetCapsuleShadowFade();
	void SetShadowLODOverrideEnabled(bool value); // Allow shadowmap rendering to request custom LOD for objects (can result in shadow mismatch, but increased GPU performance)
	bool IsShadowLODOverrideEnabled();

	// Gets pick ray according to the current screen resolution and pointer coordinates. Can be used as input into RayIntersectWorld()
	wi::primitive::Ray GetPickRay(long cursorX, long cursorY, const wi::Canvas& canvas, const wi::scene::CameraComponent& camera = wi::scene::GetCamera());


	// Add box to render in next frame. It will be rendered in DrawDebugWorld()
	void DrawBox(const wi::primitive::AABB& aabb, const XMFLOAT4& color = XMFLOAT4(1, 1, 1, 1), bool depth = true);
	void DrawBox(const XMMATRIX& boxMatrix, const XMFLOAT4& color = XMFLOAT4(1, 1, 1, 1), bool depth = true);
	void DrawBox(const XMFLOAT4X4& boxMatrix, const XMFLOAT4& color = XMFLOAT4(1, 1, 1, 1), bool depth = true);
	void DrawBox(const BoundingOrientedBox& obb, const XMFLOAT4& color = XMFLOAT4(1,1,1,1), bool depth = true);
	// Add sphere to render in next frame. It will be rendered in DrawDebugWorld()
	void DrawSphere(const wi::primitive::Sphere& sphere, const XMFLOAT4& color = XMFLOAT4(1, 1, 1, 1), bool depth = true);
	// Add capsule to render in next frame. It will be rendered in DrawDebugWorld()
	void DrawCapsule(const wi::primitive::Capsule& capsule, const XMFLOAT4& color = XMFLOAT4(1, 1, 1, 1), bool depth = true);

	struct RenderableLine
	{
		XMFLOAT3 start = XMFLOAT3(0, 0, 0);
		XMFLOAT3 end = XMFLOAT3(0, 0, 0);
		XMFLOAT4 color_start = XMFLOAT4(1, 1, 1, 1);
		XMFLOAT4 color_end = XMFLOAT4(1, 1, 1, 1);
	};
	// Add line to render in the next frame. It will be rendered in DrawDebugWorld()
	void DrawLine(const RenderableLine& line, bool depth = false);

	struct RenderableLine2D
	{
		XMFLOAT2 start = XMFLOAT2(0, 0);
		XMFLOAT2 end = XMFLOAT2(0, 0);
		XMFLOAT4 color_start = XMFLOAT4(1, 1, 1, 1);
		XMFLOAT4 color_end = XMFLOAT4(1, 1, 1, 1);
	};
	// Add 2D line to render in the next frame. It will be rendered in DrawDebugWorld() in screen space
	void DrawLine(const RenderableLine2D& line);

	void DrawAxis(const XMMATRIX& matrix, float size, bool depth = false);

	struct RenderablePoint
	{
		XMFLOAT3 position = XMFLOAT3(0, 0, 0);
		float size = 1.0f;
		XMFLOAT4 color = XMFLOAT4(1, 1, 1, 1);
	};
	// Add point to render in the next frame. It will be rendered in DrawDebugWorld() as an X
	void DrawPoint(const RenderablePoint& point, bool depth = false);

	struct RenderableTriangle
	{
		XMFLOAT3 positionA = XMFLOAT3(0, 0, 0);
		XMFLOAT4 colorA = XMFLOAT4(1, 1, 1, 1);
		XMFLOAT3 positionB = XMFLOAT3(0, 0, 0);
		XMFLOAT4 colorB = XMFLOAT4(1, 1, 1, 1);
		XMFLOAT3 positionC = XMFLOAT3(0, 0, 0);
		XMFLOAT4 colorC = XMFLOAT4(1, 1, 1, 1);
	};
	// Add triangle to render in the next frame. It will be rendered in DrawDebugWorld()
	void DrawTriangle(const RenderableTriangle& triangle, bool wireframe = false, bool depth = true);

	struct DebugTextParams
	{
		XMFLOAT3 position = XMFLOAT3(0, 0, 0);
		int pixel_height = 32;
		float scaling = 1;
		XMFLOAT4 color = XMFLOAT4(1, 1, 1, 1);
		enum FLAGS // do not change values, it's bound to lua manually!
		{
			NONE = 0,
			DEPTH_TEST = 1 << 0,		// text can be occluded by geometry
			CAMERA_FACING = 1 << 1,		// text will be rotated to face the camera
			CAMERA_SCALING = 1 << 2,	// text will be always the same size, independent of distance to camera
		};
		uint32_t flags = NONE;
	};
	// Add text to render in the next frame. It will be rendered in DrawDebugWorld()
	//	The memory to text doesn't need to be retained by the caller, as it will be copied internally
	void DrawDebugText(const char* text, const DebugTextParams& params);

	struct PaintRadius
	{
		wi::ecs::Entity objectEntity = wi::ecs::INVALID_ENTITY;
		int subset = -1;
		uint32_t uvset = 0;
		float radius = 0;
		XMUINT2 center = {};
		XMUINT2 dimensions = {};
		float rotation = 0;
		uint shape = 0; // 0: circle, 1 : square
	};
	void DrawPaintRadius(const PaintRadius& paintrad);

	struct PaintTextureParams
	{
		wi::graphics::Texture editTex; // UAV writable texture
		wi::graphics::Texture brushTex; // splat texture (optional)
		wi::graphics::Texture revealTex; // mask texture that can be revealed (optional)
		PaintTexturePushConstants push = {}; // shader parameters
	};
	void PaintIntoTexture(const PaintTextureParams& params);
	wi::Resource CreatePaintableTexture(uint32_t width, uint32_t height, uint32_t mips = 0, wi::Color initialColor = wi::Color::Transparent());

	struct PaintDecalParams
	{
		wi::ecs::Entity objectEntity = wi::ecs::INVALID_ENTITY;
		XMFLOAT4X4 decalMatrix = wi::math::IDENTITY_MATRIX;
		wi::graphics::Texture in_texture;
		wi::graphics::Texture out_texture;
		float slopeBlendPower = 0;
	};
	// Render a decal into a texture mapped onto a mesh (supports skinned mesh)
	//	objectEntity : entity that has an ObjectComponent in the scene
	//	decalMatrix : decal projection matrix in world space
	//	in_texture : texture containing the source decal
	//	out_texture : texture containing the result decal(s) wrapped onto the object
	void PaintDecalIntoObjectSpaceTexture(const PaintDecalParams& params);

	// Add voxel grid to be drawn in debug rendering phase.
	//	WARNING: This retains pointer until next call to DrawDebugScene(), so voxel grid must not be destroyed until then!
	void DrawVoxelGrid(const wi::VoxelGrid* voxelgrid);

	// Add path query to be drawn in debug rendering phase.
	//	WARNING: This retains pointer until next call to DrawDebugScene(), so path query must not be destroyed until then!
	void DrawPathQuery(const wi::PathQuery* pathquery);

	// Add trail to be drawn in debug rendering phase.
	//	WARNING: This retains pointer until next call to DrawDebugScene(), so trail must not be destroyed until then!
	void DrawTrail(const wi::TrailRenderer* trail);

	// Add a texture that should be mipmapped whenever it is feasible to do so
	void AddDeferredMIPGen(const wi::graphics::Texture& texture, bool preserve_coverage = false);
	void AddDeferredBlockCompression(const wi::graphics::Texture& texture_src, const wi::graphics::Texture& texture_bc);

	struct CustomShader
	{
		std::string name;
		uint32_t filterMask = wi::enums::FILTER_OPAQUE;
		wi::graphics::PipelineState pso[wi::enums::RENDERPASS_COUNT] = {};
		// GGMAX BR-0008: true = materials using this shader draw with the engine's own object pipeline in every pass
		// (PBR, opaque, double-sided, the material's own alpha test - DX11's AddPipelineDesc for "Tree Animate
		// Doublesided"), and pso[] is ignored. The shader keeps its slot, its name and its filterMask, so a saved
		// customShaderID still means the same shader. For GG shaders that the DX12 API cannot build a full pipeline for.
		bool ggStockPipeline = false;
		// GGMAX BR-0027: non-null = materials using this shader draw in RENDERPASS_MAIN only, with the engine's own
		// object pipeline for PBR / BLENDMODE_ALPHA / cull BACK (VS, input, depth-read transparent states - DX11's
		// AddPipelineDesc(MAIN, PBR, ALPHA, DOUBLESIDED_DISABLED)) and THIS pixel shader in place of the stock one; pso[]
		// is ignored and every other pass skips the material. For GG pixel-shader-only custom shaders ("grid Object").
		// The Shader must outlive the renderer (GG keeps it in a global).
		const wi::graphics::Shader* ggStockPS = nullptr;
	};
	// Registers a custom shader that can be set to materials. 
	//	Returns the ID of the custom shader that can be used with MaterialComponent::SetCustomShaderID()
	int RegisterCustomShader(const CustomShader& customShader);
	const wi::vector<CustomShader>& GetCustomShaders();

	// Thread-local barrier batching helpers:
	void PushBarrier(const wi::graphics::GPUBarrier& barrier);
	void FlushBarriers(wi::graphics::CommandList cmd);

	// Custom scene draw callbacks for game integration (shadow maps and env probes)
	extern void (*customDraw_ShadowMap)(const wi::primitive::Frustum*, int cascade, wi::graphics::CommandList);
	extern void (*customDraw_EnvProbe)(const wi::primitive::Sphere*, const wi::primitive::Frustum*, uint32_t frustum_count, wi::graphics::CommandList);
	// GG: the game's own casters into a spot light's shadow or one face of a point light's (its camera, viewport and scissor
	// bound); the shadow map callback above is the sun's cascades only
	extern void (*customDraw_ShadowMapLocal)(const wi::primitive::Frustum*, wi::graphics::CommandList);

	// GGMAX 1.62c: raster tangents from bind-pose buffers instead of skinned streamout
	// (diagnostic lever for the per-load tangent-w instability; harness SET_BINDPOSE_TAN)
	extern bool gg_force_bindpose_tangents;
	// GGMAX 1.62e: wetmap update pass kill-switch (streamout-stomp suspect A/B; SET_WETMAPS)
	extern bool gg_wetmap_updates_enabled;
	extern bool gg_wetmap_all; // GG: every terrain chunk keeps a wet map and all are updated every frame, as before 2026-11-11 (harness SET_WETMAPS 2)
	extern float gg_wetmap_reach; // GG: how far over the water's height a wave can wet the ground, in units (harness SET_WETMAPS reach)
	extern uint32_t gg_wetmap_stats[3]; // GG: the last frame's wet maps: objects holding one, objects and hairs updated

};

