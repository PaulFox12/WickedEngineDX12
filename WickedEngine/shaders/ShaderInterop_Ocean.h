#ifndef WI_SHADERINTEROP_OCEAN_H
#define WI_SHADERINTEROP_OCEAN_H
#include "ShaderInterop.h"

static const uint OCEAN_COMPUTE_TILESIZE = 8;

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
	uint xOceanDtxAddressOffset;
	uint xOceanDtyAddressOffset;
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
	float xOceanGGPad2;
};

#endif // WI_SHADERINTEROP_OCEAN_H
