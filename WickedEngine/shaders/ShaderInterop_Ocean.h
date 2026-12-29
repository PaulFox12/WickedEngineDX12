#ifndef WI_SHADERINTEROP_OCEAN_H
#define WI_SHADERINTEROP_OCEAN_H
#include "ShaderInterop.h"

static const uint OCEAN_COMPUTE_TILESIZE = 8;
static const uint GG_OCEAN_LOCAL_MAX = 32;	// GG (#296): the local wave layer's disturbances a frame
static const uint GG_OCEAN_LOCAL_SIZE = 512;	// GG (#296): its texels a side

CBUFFER(OceanCB, CBSLOT_OTHER_OCEAN)
{
	float4 xOceanWaterColor;
	float4 xOceanExtinctionColor;
	float4 xOceanScreenSpaceParams;

	float xOceanTexelLength;
	float xOceanPatchSizeRecip;
	float xOceanMapHalfTexel;
	float xOceanWaterHeight;

	float xOceanSurfaceDisplacementTolerance;
	uint xOceanActualDim;
	uint xOceanInWidth;
	uint xOceanOutWidth;

	uint xOceanOutHeight;
	uint xOceanSecondFieldOffset;	// the second packed FFT field (Dy); the first holds the height (real) and Dx (imaginary), a two-for-one real FFT
	float xOceanFine;		// GG (#316): wi::gg_ocean_fine: the share of finer ripples on the waves close by (0 none, as before)
	float xOceanTimeScale;

	float xOceanChoppyScale;
	float xOceanGridLen;
	float xOceanFoamUnitScale;	// converts world units to the meters the foam math was tuned in (1 = stock meters; GGMAX passes ~0.0254 for inch-scaled worlds)
	float xOceanFoamAmount;		// artistic multiplier on final foam intensity (1 = stock)

	float xOceanWaterColorDepth;	// GG delta 1.24: tints the refraction (see-through) toward xOceanWaterColor with depth so the base colour shows on transparent water. 0 = off (stock)
	float xOceanFogMin;			// GG BR-0039: DX11 water fog start (world units of view-ray water); used only when xOceanFogMax > 0
	float xOceanFogMax;			// GG BR-0039: DX11 water fog maximum; 0 = off (stock)
	float xOceanFogMinAmount;	// GG BR-0039: DX11 minimum water fog (0..1)

	float4 xOceanShoreMap;	// GG: terrain height map under the water (Ocean::SetShoreHeightMap): xy world x/z where it starts, z its world size (0 = none), w the water depth at which waves are full

	float xOceanGeomLodBias;	// GG: wi::gg_ocean_geomlod: the surface grid's wave heights read at the mip of its spacing plus this; below 0 the finest everywhere (stock)
	float xOceanTintLight;		// GG: wi::gg_ocean_tintlight: the light on the water (its diffuse light's luminance) at which the Water Base Color's see-through tint shows as chosen; less light darkens it in step; 0 = unlit (as before)
	int xOceanSkyMapIndex;		// GG: #284's sky map (wi::gg_ocean_cover), -1 none: water under cover (a bridge deck) loses the sky's light
	float xOceanSkyCoverKeep;	// GG: wi::gg_ocean_coverkeep: the share of the sky's light kept under full cover

	float4 xOceanSkyMap;		// GG: the sky map's x0, z0, 1 / width, mips
	float4 xOceanSkyHeight;		// GG: the sky map's lowest height, height range, texel, and the cover margin (wi::gg_ocean_covermargin)

	float xOceanTintProbe;		// GG: wi::gg_ocean_tintprobe (tests): above 0 the water drawn magenta where its light's luminance is over this, green under
	float xOceanTintProbeMode;	// GG: the light the probe reads: 0 all the diffuse light, 1 the sky's alone, 2 the sun's and lamps' alone
	float xOceanWaveScale;		// GG: wi::Ocean's gg_wave_scale (Lua SetWaterWaves): the waves' height and sway times this, live, no rebuild
	float xOceanUnderWindow;	// GG (#316): wi::gg_ocean_underwindow: above 0 the surface seen from under water shows the sky within Snell's window

	float4 xOceanAbsorb;		// GG (#325): wi::gg_ocean_absorb: how much of the red, green and blue light a metre of water takes, w its strength (0 none)
	float4 xOceanScatter;		// GG (#325): wi::gg_ocean_scatter: the share of the light a metre of water sends back up, by colour (0 none)

	int4 xOceanLocalIdx;		// GG (#296): the local wave layer: x this frame's state (bindless, -1 none), y last frame's (-1 none), w 1 on a fresh start
	float4 xOceanLocal;			// GG (#296): its corner's world x, z, 1 / its size in units, its texel in uv
	float4 xOceanLocalPrev;		// GG (#296): last frame's corner and 1 / size
	float4 xOceanLocalShape;	// GG (#296): the texel in units, the sea's own waves' share eased under a full calm, the foam's scale, the edge's fade (1 / its share of the square)
	int4 xOceanLocalStep;		// GG (#296): the square's move since last frame in texels (xy), its texels a side, the disturbances this frame
	float4 xOceanLocalPhys;		// GG (#296): the waves' speed (units/s), damping (1/s), the spring back to still (1/s^2), the step's time (s)
	float4 xOceanLocalDist[GG_OCEAN_LOCAL_MAX];	// GG (#296): each disturbance's x, z, radius, depth
};

#endif // WI_SHADERINTEROP_OCEAN_H
