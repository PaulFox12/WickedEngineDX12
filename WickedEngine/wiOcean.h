#pragma once
#include "CommonInclude.h"
#include "wiGraphicsDevice.h"
#include "wiFFTGenerator.h"
#include "wiScene_Decl.h"
#include "wiMath.h"

namespace wi
{
	// GG: the surface's screen grid reads the wave heights at the mip whose texel is a grid point's spacing on the water, plus
	// this many mips: turning the camera slides the grid over the waves, and waves finer than it flickered through the
	// surface; below 0 as before (the finest level everywhere, no mips made)
	extern float gg_ocean_geomlod;
	// GG: the waves' own motion in the velocity buffer, for FSR and the TAA (#283): last frame's displacement kept and each point's
	// move since then added to the camera's; 0 as before (the waves read as standing still)
	extern int gg_ocean_wavemotion;
	// GG: the Water Base Color's see-through tint lit by the light on the water (the user's run 2688: the water stayed as blue at
	// midnight and under the Long Bien deck as at noon, the tint drawn at full strength whatever the light): its colour times the
	// water's diffuse light (sun with its shadows, sky, lamps) over this luminance, at most 1; 0 as before (unlit). 2 the default:
	// overcast noon's light on open water (clear noon 3.35, dusk 0.33, night 0.31), so any day keeps the tint whole
	extern float gg_ocean_tintlight;
	// GG: water under cover in #284's sky map (the map standing over it by more than the margin, world units) keeps this share of
	// the sky's light; gg_ocean_cover 0 as before (no sky map read), 1 the default
	extern int gg_ocean_cover;
	extern float gg_ocean_coverkeep;
	extern float gg_ocean_covermargin;
	// GG: tests: above 0 the water drawn magenta where its light (gg_ocean_tintprobemode: 0 all, 1 the sky's, 2 the sun's and
	// lamps') is over this luminance, green under
	extern float gg_ocean_tintprobe;
	extern int gg_ocean_tintprobemode;

	class Ocean
	{
	public:
		struct OceanParameters
		{
			// Must be power of 2.
			int dmap_dim = 512;
			// Typical value is 1000 ~ 2000
			float patch_length = 50.0f;

			// Adjust the time interval for simulation.
			float time_scale = 0.3f;
			// Amplitude for transverse wave. Around 1.0
			float wave_amplitude = 1000.0f;
			// Wind direction. Normalization not required.
			XMFLOAT2 wind_dir = XMFLOAT2(0.8f, 0.6f);
			// Around 100 ~ 1000
			float wind_speed = 600.0f;
			// This value damps out the waves against the wind direction.
			// Smaller value means higher wind dependency.
			float wind_dependency = 0.07f;
			// The amplitude for longitudinal wave. Must be positive.
			float choppy_scale = 1.3f;


			XMFLOAT4 waterColor = XMFLOAT4(0.0f, 2.0f / 255.0f, 6.0f / 255.0f, 0.6f);
			XMFLOAT4 extinctionColor = XMFLOAT4(0, 0.9f, 1, 1);
			float waterHeight = 0.0f;
			uint32_t surfaceDetail = 4;
			float surfaceDisplacementTolerance = 2;
			// Converts world units to the meters the shore/wave foam math was tuned in.
			// 1 = stock (world is in meters). GGMAX worlds are inch-scaled and pass ~0.0254.
			float foam_unit_scale = 1.0f;
			// Artistic multiplier on final foam intensity (1 = stock look).
			float foam_amount = 1.0f;
			// Scales ONLY the refraction normal lookup used for the underwater light ripples
			// ("caustics") cast on the seabed, decoupling their size from patch_length - which
			// otherwise also drives wave size, so you cannot enlarge one without the other.
			// 1 = stock (ripple size welded to patch_length); <1 = larger ripples.
			float caustic_scale = 1.0f;
			// GG: the waves' height and their sideways sway scaled live, no rebuild (Lua SetWaterWaves: a storm's sea
			// raised over a minute): the displacement map written times this, so the normals, the foam's folding and the
			// height read back follow. 1 = as the spectrum makes them; the spectrum's own amplitude goes as its square
			float gg_wave_scale = 1.0f;

			// GG delta 1.23: underwater screen effect (underwaterCS) decoupled from the water
			// SURFACE colour/alpha, so a designer can keep transparent surface water while still
			// controlling how the SUBMERGED view fogs. underwater_fog_density 0 = fall back to
			// waterColor.a (stock behaviour); >0 = independent fog. underwater_color = the colour
			// the submerged view fogs toward (rgb; a unused). Both driven by GG's "Underwater
			// Color" + "Underwater Fog" Water-panel controls.
			float underwater_fog_density = 0.0f;
			XMFLOAT4 underwater_color = XMFLOAT4(0.0f, 0.05f, 0.12f, 1.0f);

			// GG: a script's SetWaterFog (GameGuru's DX11 under water fog): the submerged view fogs by the water's path
			// length, none nearer than gg_waterFogMin, full by gg_waterFogMax, never less than gg_waterFogMinAmount,
			// toward the water colour (underwaterCS). gg_waterFogMax 0 = off, the underwater fog above as it is
			float gg_waterFogMin = 0.0f;
			float gg_waterFogMax = 0.0f;
			float gg_waterFogMinAmount = 0.0f;

			// GG delta 1.24: tints the see-through (refraction) SURFACE view toward waterColor.rgb
			// with depth, so a chosen "Water Base Color" is visible even on fully-transparent water
			// (waterColor.a == 0) — clear shallows, coloured depths, like real water absorbing light.
			// 0 = off (stock: base colour only shows through opacity/alpha). Larger = colour reached
			// over less depth.
			float water_color_depth = 0.0f;

			// GG BR-0039: DX11's water fog on the see-through. The refraction fades toward the LIT
			// water colour (the surface's own albedo * diffuse) with the view-ray thickness of water
			// t: fade = exp(-4 (t - min) / (max - min)), capped at 1 - min_amount - DX11's
			// oceanSurfacePS water fog. Camera above water only (below, underwaterCS fogs the view).
			// water_fog_max 0 = off (stock). World units (GG: inches).
			float water_fog_min = 0.0f;
			float water_fog_max = 0.0f;
			float water_fog_min_amount = 0.0f;
		};
		void Create(const OceanParameters& params);

		void UpdateDisplacementMap(wi::graphics::CommandList cmd) const;
		void RenderForOcclusionTest(const wi::scene::CameraComponent& camera, wi::graphics::CommandList cmd) const;
		void Render(const wi::scene::CameraComponent& camera, wi::graphics::CommandList cmd) const;

		void CopyDisplacementMapReadback(wi::graphics::CommandList cmd) const;

		const wi::graphics::Texture* getDisplacementMap() const;
		const wi::graphics::Texture* getGradientMap() const;

		static void Initialize();

		// GG: terrain heights under the water (a single-channel float texture covering size x size world units from minX,
		// minZ): waves fade out as the water gets shallower than shoreDepth and stay flat over land. nullptr removes it
		static void SetShoreHeightMap(const wi::graphics::Texture* heightMap, float minX, float minZ, float size, float shoreDepth);

		bool IsValid() const { return displacementMap.IsValid(); }

		// occlusion result history bitfield (32 bit->32 frame history)
		mutable uint32_t occlusionHistory = ~0u;
		mutable int occlusionQueries[wi::graphics::GraphicsDevice::GetBufferCount()];
		inline bool IsOccluded() const
		{
			// Perform a conservative occlusion test:
			// If it is visible in any frames in the history, it is determined visible in this frame
			// But if all queries failed in the history, it is occluded.
			// If it pops up for a frame after occluded, it is visible again for some frames
			return occlusionHistory == 0;
		}

		// Return the position at world space modified by the ocean displacement map
		XMFLOAT3 GetDisplacedPosition(const XMFLOAT3& worldPosition) const;

		OceanParameters params;

	protected:
		wi::graphics::Texture displacementMap;		// (RGBA32F)
		wi::graphics::Texture gradientMap;			// (RGBA16F)
		wi::graphics::Texture gg_displacementMapPrev;	// GG: last frame's displacementMap, with its mips (gg_ocean_wavemotion)
		mutable uint64_t gg_lastStepFrame = ~0ull;

		wi::graphics::Texture displacementMap_readback[wi::graphics::GraphicsDevice::GetBufferCount()];		// (RGBA32F)
		mutable bool displacement_readback_valid[arraysize(displacementMap_readback)] = {};
		mutable uint32_t displacement_readback_index = 0;
		// GG (as Janos's fdfa510f): the displacement map is copied back for the CPU only for this many frames after the last
		// GetDisplacedPosition; GameGuru reads no wave heights, so the 4 MB copy a frame stops
		mutable uint32_t gg_readback_keepalive = 0;

		void initHeightMap(XMFLOAT2* out_h0, float* out_omega);


		// Initial height field H(0) generated by Phillips spectrum & Gauss distribution.
		wi::graphics::GPUBuffer buffer_Float2_H0;

		// Angular frequency
		wi::graphics::GPUBuffer buffer_Float_Omega;

		// Height field H(t), choppy field Dx(t) and Dy(t) in frequency domain, updated each frame.
		wi::graphics::GPUBuffer buffer_Float2_Ht;

		// Height & choppy buffer in the space domain, corresponding to H(t), Dx(t) and Dy(t)
		wi::graphics::GPUBuffer buffer_Float_Dxyz;


		wi::graphics::GPUBuffer constantBuffer;
		mutable wi::graphics::GPUBuffer indexBuffer;
		mutable wi::graphics::GPUBuffer indexBuffer_occlusionTest;
	};
}
