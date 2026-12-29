#ifndef WI_SHADERINTEROP_POSTPROCESS_H
#define WI_SHADERINTEROP_POSTPROCESS_H
#include "ShaderInterop.h"

static const uint POSTPROCESS_BLOCKSIZE = 8;
static const uint POSTPROCESS_LINEARDEPTH_BLOCKSIZE = 16;
static const uint POSTPROCESS_BLUR_GAUSSIAN_THREADCOUNT = 256;

struct PostProcess
{
	uint2 resolution;
	float2 resolution_rcp;
	float4 params0;
	float4 params1;
};

static const uint LUMINANCE_BLOCKSIZE = 32;
static const uint LUMINANCE_NUM_HISTOGRAM_BINS = LUMINANCE_BLOCKSIZE * LUMINANCE_BLOCKSIZE;
static const uint LUMINANCE_BUFFER_OFFSET_EXPOSURE = 0;
static const uint LUMINANCE_BUFFER_OFFSET_LUMINANCE = LUMINANCE_BUFFER_OFFSET_EXPOSURE + 4;
static const uint LUMINANCE_BUFFER_OFFSET_HISTOGRAM = LUMINANCE_BUFFER_OFFSET_LUMINANCE + 4;
#define luminance_adaptionrate postprocess.params0.x
#define luminance_log_min postprocess.params0.y
#define luminance_exposure_min postprocess.params0.z // GG: the adapted exposure's floor, 0 none (the log max was set here and read by no shader)
#define luminance_log_range postprocess.params0.w
#define luminance_log_range_rcp postprocess.params1.x
#define luminance_pixelcount postprocess.params1.y
#define luminance_eyeadaptionkey postprocess.params1.z
#define luminance_exposure_max postprocess.params1.w // GG: the adapted exposure's ceiling, 0 none

struct Bloom
{
	float2 resolution_rcp;
	float threshold;
	float exposure;
	int texture_input;
	int texture_output;
	int buffer_input_luminance;
	float cap;
	uint before_exposure;
	float strength;
	float screen_cap; // GG: the most a pixel adds to the bloom after the exposure and strength (0 none)
};

// the screen flare's bright pass: the bloom texture (as the tonemap takes it) and the exposure it was scaled by, so the
// pass sees the bloomed image as DX11's did
struct ScreenLensFlareBrightPush
{
	float2 resolution_rcp;
	float threshold;
	float cap;

	uint nosky;
	int texture_input;
	int texture_depth_buffer;
	int texture_output;

	int texture_bloom;
	int buffer_input_luminance;
	float exposure;
	float bloom_radius;
};

// within the default root signature's 12 values, as every push constant struct must be
struct ScreenLensFlarePush
{
	float2 resolution_rcp;
	float threshold;
	float cap;

	float spacing;
	float halo;
	float mip;
	float intensity;

	uint nosky;
	int texture_input;
	int texture_aux; // the depth for the bright pass, the flare for the combine
	int texture_output;
};

#define lineardepth_inputresolution postprocess.params0.xy
#define lineardepth_inputresolution_rcp postprocess.params0.zw

static const uint SSR_TILESIZE = 32;
#define ssr_roughness_cutoff postprocess.params0.z
#define ssr_frame postprocess.params0.w
#define ssr_ratiofactorx postprocess.params1.x
#define ssr_ratiofactory postprocess.params1.y
#define ssr_downscalefactor postprocess.params1.z

#define ssao_range postprocess.params0.x
#define ssao_samplecount postprocess.params0.y
#define ssao_power postprocess.params0.z

#define rtao_range ssao_range
#define rtao_power ssao_power

#define rtshadow_denoise_lightindex postprocess.params0.y

#define rtdiffuse_range ssao_range
#define rtdiffuse_frame ssr_frame
#define rtdiffuse_downscalefactor ssr_downscalefactor
#define ssgi_frame ssr_frame

#define rtreflection_range ssao_range
#define rtreflection_roughness_cutoff ssr_roughness_cutoff
#define rtreflection_frame ssr_frame
#define rtreflection_downscalefactor ssr_downscalefactor

static const uint POSTPROCESS_HBAO_THREADCOUNT = 320;
#define hbao_direction postprocess.params0.xy
#define hbao_power postprocess.params0.z
#define hbao_uv_to_view_A postprocess.params1.xy
#define hbao_uv_to_view_B postprocess.params1.zw

#define volumetricclouds_frame postprocess.params1.x

static const uint POSTPROCESS_MSAO_BLOCKSIZE = 16;
struct MSAO
{
	float4 xInvThicknessTable[3];
	float4 xSampleWeightTable[3];
	float2 xInvSliceDimension;
	float xRejectFadeoff;
	float xRcpAccentuation;
};
CONSTANTBUFFER(msao, MSAO, CBSLOT_MSAO);

//#define MSAO_SAMPLE_EXHAUSTIVELY
// GGMAX 3.126b: depth pyramid pick for the MSAO prepare passes (msao_preparedepthbuffers1/2CS).
// Stock MiniEngine keeps the top-left texel of every 2x2 block, so a post or gap a few pixels wide is in a
// coarse level at some camera angles and missing at others - large AO bands that pop with a sub-pixel turn.
// gg_mode 0 = stock; 1 = where the block's depth range exceeds gg_edge (relative) take its FARTHEST depth;
// 2 = take its NEAREST there. Blocks without an edge keep the stock texel, so smooth surfaces are unchanged.
struct MSAO_PREPARE
{
	uint gg_mode;
	float gg_edge;
	uint2 gg_pad;
};
struct MSAO_UPSAMPLE
{
	float2 InvLowResolution;
	float2 InvHighResolution;
	float NoiseFilterStrength;
	float StepSize;
	float kBlurTolerance;
	float kUpsampleTolerance;
};

struct ShadingRateClassification
{
	uint TileSize;
	uint SHADING_RATE_1X1;
	uint SHADING_RATE_1X2;
	uint SHADING_RATE_2X1;

	uint SHADING_RATE_2X2;
	uint SHADING_RATE_2X4;
	uint SHADING_RATE_4X2;
	uint SHADING_RATE_4X4;
};

struct FSR
{
	uint4 Const0;
	uint4 Const1;
	uint4 Const2;
	uint4 Const3;
};
CONSTANTBUFFER(fsr, FSR, CBSLOT_FSR);

static const uint MOTIONBLUR_TILESIZE = 32;
#define motionblur_strength postprocess.params0.x
// GG (#338): 1 blurs what moves by itself and not what the camera's move does, and the depth without the first person gun (a
// bindless texture's index + 1, 0 none)
#define motionblur_gg_objects postprocess.params0.y
#define motionblur_gg_noweapon postprocess.params0.z

static const uint DEPTHOFFIELD_TILESIZE = 32;
#define dof_cocscale postprocess.params0.x
#define dof_maxcoc postprocess.params0.y
// GG (#314): the focus blur in place of the camera's focal length and aperture: where its focus is kept (a bindless buffer, 0 none),
// the blur's radius in pixels a unit of inverse distance, and nearer than what all stays sharp (the gun in hand)
#define dof_gg_focus postprocess.params1.x
#define dof_gg_scale postprocess.params1.y
#define dof_gg_near postprocess.params1.z

enum TONEMAP_FLAGS
{
	TONEMAP_FLAG_DITHER = 1 << 0,
	TONEMAP_FLAG_ACES = 1 << 1,
	TONEMAP_FLAG_SRGB = 1 << 2,
	TONEMAP_FLAG_GG_ACES_CURVE = 1 << 4, // GG: with TONEMAP_FLAG_ACES, the curve alone, without the colour matrices (DX11's)
	TONEMAP_FLAG_GAMMA = 1 << 3, // GG: the sRGB output as a 1/gamma power, the gamma in the hdr calibration's half
};
struct PushConstantsTonemap
{
	float2 resolution_rcp;
	uint2 exposure_brightness_contrast_saturation;

	int texture_input;
	int buffer_input_luminance;
	int texture_input_distortion;
	int texture_colorgrade_lookuptable;

	int texture_bloom;
	int texture_output;
	int texture_input_distortion_overlay;
	uint flags_hdrcalibration; // bits 8-15: the bloom radius, 0-255 for 0-2
};

struct PostprocessTileStatistics
{
	IndirectDispatchArgs dispatch_earlyexit;
	IndirectDispatchArgs dispatch_cheap;
	IndirectDispatchArgs dispatch_expensive;
};

// GG: the sky's light held back by the buildings and hills round a point (#284, ggSkyVisibilityCS), after the AO
// GG (#311): the characters' soft shadows (ggCapsuleShadowCS.hlsl), everything in the camera's own space
// (GG_CAPSULE_CHARACTERS and GG_CAPSULE_BONES are in ShaderInterop_Renderer.h)
CBUFFER(GGCapsuleCB, CBSLOT_MSAO)
{
	float4 ggcap_axis;		// the way the soft light comes from, half its cone's angle in w
	uint2 ggcap_size;
	uint2 ggcap_from;
	uint ggcap_count;
	float ggcap_strength;
	uint ggcap_only;		// the character this dispatch is for: each has its own square of the screen
	float ggcap_pad;
	float4 ggcap_character[GG_CAPSULE_CHARACTERS];	// its middle, how far its shadow reaches in w
	float4 ggcap_a[GG_CAPSULE_CHARACTERS * GG_CAPSULE_BONES];	// a capsule's one end, its radius in w (0 none)
	float4 ggcap_b[GG_CAPSULE_CHARACTERS * GG_CAPSULE_BONES];	// its other end; the first one's w how much of the character's shadow is left
};

CBUFFER(GGSkyVisCB, CBSLOT_MSAO)
{
	float4 ggsky_map; // the height map's x and z at its corner, 1 / its width in world units, its mips
	float4 ggsky_height; // the height of 0, the height of 1 less that, a texel's width, the height over a point that covers it
	float4 ggsky_march; // the first step, the reach, each step's growth, the start's push out of the pixel's own building
	float4 ggsky_look; // strength, the share of the hidden sky's light the bounce gives back, the gun's drop (its point pass) or 1 a quarter of the directions a frame (the march), 1 the apply's fetch by depth
	uint2 ggsky_resolution; // the half resolution target's size
	float2 ggsky_resolution_rcp;
	int ggsky_map_index;
	int ggsky_half_index;
	int ggsky_debug; // 1: the apply pass writes the share seen in place of the AO
	float ggsky_trees; // the tree crowns' weight, 0 when the map has no crowns' channel (#291)
	int ggsky_noweapon; // 1 the march leaves the first person gun out (gg_depth_noweapon)
	int3 ggsky_padding;
};


#endif // WI_SHADERINTEROP_POSTPROCESS_H
