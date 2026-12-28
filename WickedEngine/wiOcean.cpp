#include "wiOcean.h"
#include "wiRenderer.h"
#include "wiResourceManager.h"
#include "shaders/ShaderInterop_Ocean.h"
#include "wiScene.h"
#include "wiBacklog.h"
#include "wiEventHandler.h"
#include "wiTimer.h"
#include "perlin.h"
#include "wiVector.h"

#include <algorithm>
#include <mutex>
#include <mutex>
#include <random>

using namespace wi::graphics;
using namespace wi::scene;

namespace wi
{
	float gg_ocean_geomlod = 0.5f;
	int gg_ocean_far = 0;
	float gg_ocean_fine = 0.0f;
	float gg_ocean_farslope = 1.0f;
	int gg_ocean_wavemotion = 1;
	float gg_ocean_tintlight = 2.0f;
	int gg_ocean_cover = 1;
	float gg_ocean_coverkeep = 0.25f;
	float gg_ocean_covermargin = 125.0f;
	float gg_ocean_tintprobe = 0.0f;
	int gg_ocean_tintprobemode = 0;
	int gg_ocean_local = 1;
	float gg_ocean_local_texel = 15.625f;
	float gg_ocean_local_speed = 160.0f;
	float gg_ocean_local_damp = 0.5f;
	float gg_ocean_local_spring = 10.0f;
	float gg_ocean_local_calm = 0.75f;
	float gg_ocean_local_foam = 1.0f;
	float gg_ocean_local_linger = 12.0f;

	// GG (#296): the disturbances waiting for the next step, the time of the last, the counts
	static std::mutex gg_local_lock;
	static wi::vector<XMFLOAT4> gg_local_pending;
	static wi::vector<std::pair<XMFLOAT4, float>> gg_local_held; // disturbances held to a scene time (splashes)
	static float gg_local_last_push = -1e9f;
	static bool gg_local_clear = false;
	static GGOceanLocalStats gg_local_stats;

	bool GG_AddWaterDisturbance(float x, float z, float radius, float depth, float hold)
	{
		if (!std::isfinite(x) || !std::isfinite(z) || !std::isfinite(radius) || !std::isfinite(depth) || !std::isfinite(hold))
			return false;
		std::scoped_lock lck(gg_local_lock);
		if (gg_local_pending.size() + gg_local_held.size() >= GG_OCEAN_LOCAL_MAX)
		{
			gg_local_stats.dropped++;
			return false;
		}
		if (hold > 0)
			gg_local_held.push_back(std::make_pair(XMFLOAT4(x, z, radius, depth), wi::scene::GetScene().time + std::min(hold, 10.0f)));
		else
			gg_local_pending.push_back(XMFLOAT4(x, z, radius, depth));
		gg_local_stats.added++;
		return true;
	}
	void GG_ClearWaterDisturbances()
	{
		std::scoped_lock lck(gg_local_lock);
		gg_local_pending.clear();
		gg_local_held.clear();
		gg_local_clear = true;
	}
	GGOceanLocalStats GG_OceanLocalStats()
	{
		std::scoped_lock lck(gg_local_lock);
		return gg_local_stats;
	}

	namespace ocean_internal
	{
		// GG: terrain under the water, set by the application (Ocean::SetShoreHeightMap)
		const Texture* shoreHeightMap = nullptr;
		XMFLOAT4 shoreMapParams = XMFLOAT4(0, 0, 0, 0);

		Shader		updateSpectrumCS;
		Shader		updateDisplacementMapCS;
		Shader		updateGradientFoldingCS;
		Shader		oceanSurfVS;
		Shader		wireframePS;
		Shader		oceanSurfPS;
		Shader		ggLocalWaveCS; // GG (#296)
		Texture		gg_perlinTex; // GG (#316)

		RasterizerState		rasterizerState;
		RasterizerState		wireRS;
		DepthStencilState	depthStencilState, depthStencilState_occlusionTest;
		BlendState			blendState, blendState_occlusionTest;

		PipelineState PSO, PSO_wire, PSO_occlusionTest;


		void LoadShaders()
		{
			wi::renderer::LoadShader(ShaderStage::CS, updateSpectrumCS, "oceanSimulatorCS.cso");
			wi::renderer::LoadShader(ShaderStage::CS, updateDisplacementMapCS, "oceanUpdateDisplacementMapCS.cso");
			wi::renderer::LoadShader(ShaderStage::CS, updateGradientFoldingCS, "oceanUpdateGradientFoldingCS.cso");

			wi::renderer::LoadShader(ShaderStage::VS, oceanSurfVS, "oceanSurfaceVS.cso");

			wi::renderer::LoadShader(ShaderStage::PS, oceanSurfPS, "oceanSurfacePS.cso");
			wi::renderer::LoadShader(ShaderStage::PS, wireframePS, "oceanSurfaceSimplePS.cso");
			wi::renderer::LoadShader(ShaderStage::CS, ggLocalWaveCS, "oceanLocalWaveCS.cso"); // GG (#296)


			GraphicsDevice* device = wi::graphics::GetDevice();

			{
				PipelineStateDesc desc;
				desc.vs = &oceanSurfVS;
				desc.ps = &oceanSurfPS;
				desc.bs = &blendState;
				desc.rs = &rasterizerState;
				desc.dss = &depthStencilState;
				device->CreatePipelineState(&desc, &PSO);

				desc.ps = &wireframePS;
				desc.rs = &wireRS;
				device->CreatePipelineState(&desc, &PSO_wire);

				desc.ps = {};
				desc.rs = &rasterizerState;
				desc.bs = &blendState_occlusionTest;
				desc.dss = &depthStencilState_occlusionTest;
				device->CreatePipelineState(&desc, &PSO_occlusionTest);
			}
		}
	}
	using namespace ocean_internal;


#define HALF_SQRT_2	0.7071068f
#define GRAV_ACCEL	981.0f	// The acceleration of gravity, cm/s^2

	// GG: the wave pattern from its own generator, seeded the same at each initHeightMap, so the same parameters always make
	// the same sea. With rand() every rebuild (GameGuru's full visuals refresh did one) made a new pattern, and took over a
	// million numbers from the game's rand() sequence (four for each of the 513 x 513 points of the default map)
	static std::mt19937 g_OceanRandom;
	static float OceanRandom01()
	{
		return (g_OceanRandom() >> 8) * (1.0f / 16777216.0f);
	}

	// Generating gaussian random number with mean 0 and standard deviation 1.
	float Gauss()
	{
		float u1 = OceanRandom01();
		float u2 = OceanRandom01();
		if (u1 < 1e-6f)
			u1 = 1e-6f;
		return std::sqrt(-2 * logf(u1)) * cosf(2 * XM_PI * u2);
	}

	// Phillips Spectrum
	// K: normalized wave vector, W: wind direction, v: wind velocity, a: amplitude constant
	float Phillips(XMFLOAT2 K, XMFLOAT2 W, float v, float a, float dir_depend)
	{
		// largest possible wave from constant wind of velocity v
		float l = v * v / GRAV_ACCEL;
		// damp out waves with very small length w << l
		float w = l / 1000;

		float Ksqr = K.x * K.x + K.y * K.y;
		float Kcos = K.x * W.x + K.y * W.y;
		float phillips = a * expf(-1 / (l * l * Ksqr)) / (Ksqr * Ksqr * Ksqr) * (Kcos * Kcos);

		// filter out waves moving opposite to wind
		if (Kcos < 0)
			phillips *= dir_depend;

		// damp out waves with very small length w << l
		return phillips * expf(-Ksqr * w * w);
	}



	void Ocean::Create(const OceanParameters& params)
	{
		this->params = params;
		for (int i = 0; i < arraysize(occlusionQueries); ++i)
		{
			occlusionQueries[i] = -1;
		}

		GraphicsDevice* device = wi::graphics::GetDevice();

		// Height map H(0)
		int height_map_size = (params.dmap_dim + 4) * (params.dmap_dim + 1);
		wi::vector<XMFLOAT2> h0_data(height_map_size);
		wi::vector<float> omega_data(height_map_size);
		initHeightMap(h0_data.data(), omega_data.data());

		int hmap_dim = params.dmap_dim;
		int input_full_size = (hmap_dim + 4) * (hmap_dim + 1);
		// This value should be (hmap_dim / 2 + 1) * hmap_dim, but we use full sized buffer here for simplicity.
		int input_half_size = hmap_dim * hmap_dim;
		int output_size = hmap_dim * hmap_dim;

		GPUBufferDesc buf_desc;
		buf_desc.usage = Usage::DEFAULT;
		buf_desc.bind_flags = BindFlag::UNORDERED_ACCESS | BindFlag::SHADER_RESOURCE;
		buf_desc.misc_flags = ResourceMiscFlag::BUFFER_STRUCTURED;

		// RW buffer allocations
		// H0
		buf_desc.stride = sizeof(float2);
		buf_desc.size = buf_desc.stride * input_full_size;
		device->CreateBuffer(&buf_desc, h0_data.data(), &buffer_Float2_H0);

		// Notice: The following 3 buffers should be half sized buffer because of conjugate symmetric input. But
		// we use full sized buffers due to the CS4.0 restriction.

		// Put H(t), Dx(t) and Dy(t) into one buffer because CS4.0 allows only 1 UAV at a time
		buf_desc.stride = sizeof(float2);
		buf_desc.size = buf_desc.stride * 2 * input_half_size; // H(t) and Dx(t) share one complex field, Dy(t) the second (oceanSimulatorCS)
		device->CreateBufferZeroed(&buf_desc, &buffer_Float2_Ht);

		// omega
		buf_desc.stride = sizeof(float);
		buf_desc.size = buf_desc.stride * input_full_size;
		device->CreateBuffer(&buf_desc, omega_data.data(), &buffer_Float_Omega);

		// Notice: The following 3 should be real number data. But here we use the complex numbers and C2C FFT
		// due to the CS4.0 restriction.
		// Put Dz, Dx and Dy into one buffer because CS4.0 allows only 1 UAV at a time
		buf_desc.stride = sizeof(float2);
		buf_desc.size = buf_desc.stride * 2 * output_size;
		device->CreateBufferZeroed(&buf_desc, &buffer_Float_Dxyz);

		TextureDesc tex_desc;
		tex_desc.width = hmap_dim;
		tex_desc.height = hmap_dim;
		tex_desc.array_size = 1;
		tex_desc.sample_count = 1;
		tex_desc.usage = Usage::DEFAULT;
		tex_desc.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;

		tex_desc.format = Format::R16G16B16A16_FLOAT;
		tex_desc.mip_levels = 0;
		tex_desc.layout = ResourceState::SHADER_RESOURCE_COMPUTE;
		device->CreateTexture(&tex_desc, nullptr, &gradientMap);
		device->SetName(&gradientMap, "gradientMap");

		for (uint32_t i = 0; i < gradientMap.GetDesc().mip_levels; ++i)
		{
			int subresource_index;
			subresource_index = device->CreateSubresource(&gradientMap, SubresourceType::SRV, 0, 1, i, 1);
			assert(subresource_index == i);
			subresource_index = device->CreateSubresource(&gradientMap, SubresourceType::UAV, 0, 1, i, 1);
			assert(subresource_index == i);
		}

		tex_desc.format = Format::R32G32B32A32_FLOAT;
		// GG: a full mip chain, made after each simulation step, for the surface grid to read at its own spacing (gg_ocean_geomlod)
		tex_desc.mip_levels = GetMipCount(tex_desc.width, tex_desc.height);
		wi::vector<XMFLOAT4> displacementdata(tex_desc.width * tex_desc.height); // zero init the heightmap to be valid before first simulation
		std::fill(displacementdata.begin(), displacementdata.end(), XMFLOAT4(0, 0, 0, 0));
		wi::vector<SubresourceData> initdata(tex_desc.mip_levels);
		for (uint32_t i = 0; i < tex_desc.mip_levels; ++i)
		{
			initdata[i].data_ptr = displacementdata.data();
			initdata[i].row_pitch = std::max(1u, tex_desc.width >> i) * sizeof(XMFLOAT4);
		}
		tex_desc.layout = ResourceState::COPY_SRC | ResourceState::SHADER_RESOURCE_COMPUTE;
		device->CreateTexture(&tex_desc, initdata.data(), &displacementMap);
		device->SetName(&displacementMap, "displacementMap");
		{
			TextureDesc gg_desc = tex_desc;
			gg_desc.bind_flags = BindFlag::SHADER_RESOURCE;
			gg_desc.layout = ResourceState::SHADER_RESOURCE;
			device->CreateTexture(&gg_desc, initdata.data(), &gg_displacementMapPrev);
			device->SetName(&gg_displacementMapPrev, "displacementMapPrev");
		}
		for (uint32_t i = 0; i < displacementMap.GetDesc().mip_levels; ++i)
		{
			int subresource_index;
			subresource_index = device->CreateSubresource(&displacementMap, SubresourceType::SRV, 0, 1, i, 1);
			assert(subresource_index == i);
			subresource_index = device->CreateSubresource(&displacementMap, SubresourceType::UAV, 0, 1, i, 1);
			assert(subresource_index == i);
		}
		tex_desc.mip_levels = 1;

		for (uint32_t i = 0; i < arraysize(displacementMap_readback); ++i)
		{
			tex_desc.usage = Usage::READBACK;
			tex_desc.bind_flags = BindFlag::NONE;
			tex_desc.layout = ResourceState::COPY_DST;
			device->CreateTexture(&tex_desc, nullptr, &displacementMap_readback[i]);
			device->SetName(&displacementMap_readback[i], "displacementMap_readback[i]");
		}

		GPUBufferDesc cb_desc;
		cb_desc.usage = Usage::DEFAULT;
		cb_desc.bind_flags = BindFlag::CONSTANT_BUFFER;
		cb_desc.size = sizeof(OceanCB);
		device->CreateBuffer(&cb_desc, nullptr, &constantBuffer);
	}

	XMFLOAT3 Ocean::GetDisplacedPosition(const XMFLOAT3& worldPosition) const
	{
		XMFLOAT3 ocean_pos = XMFLOAT3(worldPosition.x, params.waterHeight, worldPosition.z);
		gg_readback_fresh = gg_readback_keepalive > 0 && displacement_readback_valid[displacement_readback_index];
		// GG: the readback kept going about three seconds after heights are asked for (a 512 x 512 copy a frame), so a script
		// asking once a second still reads current waves (60 frames ran out between run BI's readings and they read stale)
		gg_readback_keepalive = 180;
		if (displacement_readback_valid[displacement_readback_index])
		{
			const Texture& tex = displacementMap_readback[displacement_readback_index];
			const uint8_t* bytedata = (const uint8_t*)tex.mapped_data;
			if (bytedata != nullptr)
			{
				const float patch_size_rcp = 0.0254f / params.patch_length; // GG: per world unit (an inch), as the shaders take it
				const XMFLOAT2 uv = XMFLOAT2(frac(ocean_pos.x * patch_size_rcp), frac(ocean_pos.z * patch_size_rcp));
				const XMFLOAT2 fpixel = XMFLOAT2(uv.x * (tex.desc.width - 1), uv.y * (tex.desc.height - 1));
				const XMFLOAT2 pixel_frac = XMFLOAT2(frac(fpixel.x), frac(fpixel.y));
				const XMUINT2 pixel_tl = XMUINT2((uint32_t)std::floor(fpixel.x), (uint32_t)std::floor(fpixel.y));
				const XMUINT2 pixel_tr = XMUINT2((uint32_t)std::ceil(fpixel.x), (uint32_t)std::floor(fpixel.y));
				const XMUINT2 pixel_bl = XMUINT2((uint32_t)std::floor(fpixel.x), (uint32_t)std::ceil(fpixel.y));
				const XMUINT2 pixel_br = XMUINT2((uint32_t)std::ceil(fpixel.x), (uint32_t)std::ceil(fpixel.y));
				const XMFLOAT4& displacement_tl = ((const XMFLOAT4*)(bytedata + pixel_tl.y * tex.mapped_subresources[0].row_pitch))[pixel_tl.x];
				const XMFLOAT4& displacement_tr = ((const XMFLOAT4*)(bytedata + pixel_tr.y * tex.mapped_subresources[0].row_pitch))[pixel_tr.x];
				const XMFLOAT4& displacement_bl = ((const XMFLOAT4*)(bytedata + pixel_bl.y * tex.mapped_subresources[0].row_pitch))[pixel_bl.x];
				const XMFLOAT4& displacement_br = ((const XMFLOAT4*)(bytedata + pixel_br.y * tex.mapped_subresources[0].row_pitch))[pixel_br.x];
				const XMFLOAT4 xxxx = XMFLOAT4(displacement_bl.x, displacement_br.x, displacement_tr.x, displacement_tl.x);
				const XMFLOAT4 yyyy = XMFLOAT4(displacement_bl.y, displacement_br.y, displacement_tr.y, displacement_tl.y);
				const XMFLOAT4 zzzz = XMFLOAT4(displacement_bl.z, displacement_br.z, displacement_tr.z, displacement_tl.z);
				const XMFLOAT4 wwww = XMFLOAT4(displacement_bl.w, displacement_br.w, displacement_tr.w, displacement_tl.w);
				const XMFLOAT4 displacement = XMFLOAT4(
					bilinear(xxxx, pixel_frac),
					bilinear(yyyy, pixel_frac),
					bilinear(zzzz, pixel_frac),
					bilinear(wwww, pixel_frac)
				);
				// xzy swizzle is on purpose, that's how the data is generated on GPU:
				// GG: the displacement is in metres, GameGuru's world in inches
				ocean_pos.x += displacement.x * 39.37f;
				ocean_pos.y += displacement.z * 39.37f;
				ocean_pos.z += displacement.y * 39.37f;
			}
		}
		return ocean_pos;
	}

	// Initialize the vector field.
	// wlen_x: width of wave tile, in meters
	// wlen_y: length of wave tile, in meters
	void Ocean::initHeightMap(XMFLOAT2* out_h0, float* out_omega)
	{
		int i, j;
		XMFLOAT2 K;
		g_OceanRandom.seed(5489u); // GG: the same pattern each time (Gauss)

		XMFLOAT2 wind_dir;
		XMStoreFloat2(&wind_dir, XMVector2Normalize(XMLoadFloat2(&params.wind_dir)));
		float a = params.wave_amplitude * 1e-7f;	// It is too small. We must scale it for editing.
		float v = params.wind_speed;
		float dir_depend = params.wind_dependency;

		int height_map_dim = params.dmap_dim;
		float patch_length = params.patch_length;


		for (i = 0; i <= height_map_dim; i++)
		{
			// K is wave-vector, range [-|DX/W, |DX/W], [-|DY/H, |DY/H]
			K.y = (-height_map_dim / 2.0f + i) * (2 * XM_PI / patch_length);

			for (j = 0; j <= height_map_dim; j++)
			{
				K.x = (-height_map_dim / 2.0f + j) * (2 * XM_PI / patch_length);

				float phil = (K.x == 0 && K.y == 0) ? 0 : std::sqrt(Phillips(K, wind_dir, v, a, dir_depend));

				out_h0[i * (height_map_dim + 4) + j].x = float(phil * Gauss() * HALF_SQRT_2);
				out_h0[i * (height_map_dim + 4) + j].y = float(phil * Gauss() * HALF_SQRT_2);

				// The angular frequency is following the dispersion relation:
				//            out_omega^2 = g*k
				// The equation of Gerstner wave:
				//            x = x0 - K/k * A * sin(dot(K, x0) - sqrt(g * k) * t), x is a 2D vector.
				//            z = A * cos(dot(K, x0) - sqrt(g * k) * t)
				// Gerstner wave shows that a point on a simple sinusoid wave is doing a uniform circular
				// motion with the center (x0, y0, z0), radius A, and the circular plane is parallel to
				// vector K.
				out_omega[i * (height_map_dim + 4) + j] = std::sqrt(GRAV_ACCEL * sqrtf(K.x * K.x + K.y * K.y));
			}
		}
	}

	OceanCB GetOceanCBAtDim(const Ocean::OceanParameters& params, uint2 dim)
	{
		OceanCB cb = {};
		uint32_t actual_dim = params.dmap_dim;
		uint32_t input_width = actual_dim + 4;
		uint32_t output_width = actual_dim;
		uint32_t output_height = actual_dim;
		uint32_t second_field_offset = actual_dim * actual_dim;
		cb.xOceanActualDim = actual_dim;
		cb.xOceanInWidth = input_width;
		cb.xOceanOutWidth = output_width;
		cb.xOceanOutHeight = output_height;
		cb.xOceanSecondFieldOffset = second_field_offset;

		cb.xOceanTimeScale = params.time_scale;
		cb.xOceanChoppyScale = params.choppy_scale;
		cb.xOceanGridLen = params.dmap_dim / params.patch_length;

		cb.xOceanWaterColor = params.waterColor;
		cb.xOceanExtinctionColor = XMFLOAT4(1 - params.extinctionColor.x, 1 - params.extinctionColor.y, 1 - params.extinctionColor.z, 1);
		cb.xOceanWaterColorDepth = params.water_color_depth; // GG delta 1.24
		cb.xOceanFogMin = std::max(0.0f, params.water_fog_min); // GG BR-0039
		cb.xOceanFogMax = std::max(0.0f, params.water_fog_max);
		cb.xOceanFogMinAmount = std::min(1.0f, std::max(0.0f, params.water_fog_min_amount));
		cb.xOceanTexelLength = params.patch_length / params.dmap_dim;
		cb.xOceanScreenSpaceParams.x = (float)dim.x;
		cb.xOceanScreenSpaceParams.y = (float)dim.y;
		cb.xOceanScreenSpaceParams.z = 1.0f / cb.xOceanScreenSpaceParams.x;
		cb.xOceanScreenSpaceParams.w = 1.0f / cb.xOceanScreenSpaceParams.y;
		cb.xOceanPatchSizeRecip = 0.0254f / params.patch_length; // GG: per world unit (GameGuru's inch), the patch length in metres, as DX11's Wicked
		cb.xOceanMapHalfTexel = 0.5f / params.dmap_dim;
		cb.xOceanWaterHeight = params.waterHeight;
		cb.xOceanSurfaceDisplacementTolerance = std::max(1.0f, params.surfaceDisplacementTolerance);
		cb.xOceanFoamUnitScale = std::max(0.000001f, params.foam_unit_scale);
		cb.xOceanFoamAmount = std::max(0.0f, params.foam_amount);
		cb.xOceanWaveScale = std::isfinite(params.gg_wave_scale) ? std::max(0.0f, std::min(8.0f, params.gg_wave_scale)) : 1.0f;
		cb.xOceanShoreMap = (shoreHeightMap != nullptr && shoreHeightMap->IsValid()) ? shoreMapParams : XMFLOAT4(0, 0, 0, 0);
		cb.xOceanGeomLodBias = gg_ocean_geomlod;
		// GG (#316): Wicked's noise slope is 0.000005 x the wave amplitude for a 50 m patch of 512; a slope goes with the texel here
		cb.xOceanFar = XMFLOAT4((float)gg_ocean_far, std::min(1.0f, std::max(0.0f, gg_ocean_fine)), 0.000005f * params.wave_amplitude * cb.xOceanWaveScale * (cb.xOceanTexelLength / (50.0f / 512.0f)) * gg_ocean_farslope, 0);
		cb.xOceanTintLight = std::max(0.0f, gg_ocean_tintlight);
		cb.xOceanSkyCoverKeep = std::min(1.0f, std::max(0.0f, gg_ocean_coverkeep));
		cb.xOceanTintProbe = gg_ocean_tintprobe;
		cb.xOceanTintProbeMode = (float)gg_ocean_tintprobemode;
		cb.xOceanLocalIdx = XMINT4(-1, -1, 0, 0); // GG (#296): no local wave layer unless UpdateDisplacementMap steps one
		cb.xOceanSkyMapIndex = -1;
		if (gg_ocean_cover != 0)
		{
			XMFLOAT4 at, height;
			const int index = wi::renderer::GG_SkyMap_Descriptor(&at, &height);
			if (index >= 0)
			{
				cb.xOceanSkyMapIndex = index;
				cb.xOceanSkyMap = at;
				cb.xOceanSkyHeight = height;
				cb.xOceanSkyHeight.w = std::max(1.0f, gg_ocean_covermargin);
			}
		}

		return cb;
	}

	void Ocean::UpdateDisplacementMap(CommandList cmd) const
	{
		GraphicsDevice* device = wi::graphics::GetDevice();

		device->EventBegin("Ocean Simulation", cmd);

		// GG: last frame's displacement kept for the waves' own motion (#283): copied before the step when the last step was the last
		// frame's, else after it (the first step after frames without one moves nothing)
		const uint64_t gg_frame = device->GetFrameCount();
		const bool gg_keep = gg_ocean_wavemotion != 0 && gg_displacementMapPrev.IsValid() && gg_lastStepFrame != gg_frame;
		const bool gg_before = gg_keep && gg_lastStepFrame + 1 == gg_frame;
		auto gg_copyprev = [&]() {
			device->Barrier(GPUBarrier::Image(&gg_displacementMapPrev, gg_displacementMapPrev.desc.layout, ResourceState::COPY_DST), cmd);
			device->CopyResource(&gg_displacementMapPrev, &displacementMap, cmd);
			device->Barrier(GPUBarrier::Image(&gg_displacementMapPrev, ResourceState::COPY_DST, gg_displacementMapPrev.desc.layout), cmd);
		};
		if (gg_before)
			gg_copyprev();
		gg_lastStepFrame = gg_frame;

		const uint2 dim = uint2(160 * params.surfaceDetail, 90 * params.surfaceDetail);
		OceanCB cb = GetOceanCBAtDim(params, dim);

		// GG (#296): the local wave layer: stepped below, after the sea's own waves, while disturbances come and for
		// gg_ocean_local_linger seconds after; its square follows the camera in whole texels
		bool gg_local_step = false;
		{
			wi::vector<XMFLOAT4> gg_dist;
			bool gg_clear = false;
			const float gg_now = wi::scene::GetScene().time;
			{
				std::scoped_lock lck(gg_local_lock);
				gg_dist.swap(gg_local_pending);
				gg_clear = gg_local_clear;
				gg_local_clear = false;
				// the held ones while their time lasts (a scene time behind them, a level loaded again, lets them go)
				for (size_t i = 0; i < gg_local_held.size();)
				{
					if (gg_local_held[i].second > gg_now && gg_local_held[i].second - gg_now <= 10.0f)
					{
						gg_dist.push_back(gg_local_held[i].first);
						++i;
					}
					else
					{
						gg_local_held[i] = gg_local_held.back();
						gg_local_held.pop_back();
					}
				}
			}
			if (gg_clear)
			{
				gg_local_last_push = -1e9f;
				gg_localLive = false;
			}
			if (!gg_dist.empty())
				gg_local_last_push = gg_now;
			const bool gg_want = gg_ocean_local != 0 && gg_now >= gg_local_last_push && gg_now - gg_local_last_push < gg_ocean_local_linger;
			if (gg_want && !gg_localState[0].IsValid())
			{
				TextureDesc gg_desc;
				gg_desc.width = GG_OCEAN_LOCAL_SIZE;
				gg_desc.height = GG_OCEAN_LOCAL_SIZE;
				gg_desc.format = Format::R16G16B16A16_FLOAT;
				gg_desc.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
				gg_desc.layout = ResourceState::SHADER_RESOURCE_COMPUTE;
				for (int i = 0; i < 2; ++i)
				{
					device->CreateTexture(&gg_desc, nullptr, &gg_localState[i]);
					device->SetName(&gg_localState[i], "Ocean::gg_localState");
				}
			}
			if (gg_want && gg_localState[0].IsValid() && gg_localState[1].IsValid())
			{
				const int N = (int)GG_OCEAN_LOCAL_SIZE;
				const float texel = std::max(1.0f, gg_ocean_local_texel);
				const XMFLOAT3 eye = wi::scene::GetCamera().Eye;
				const XMINT2 origin = XMINT2((int)std::floor(eye.x / texel) - N / 2, (int)std::floor(eye.z / texel) - N / 2);
				const XMINT2 shift = XMINT2(origin.x - gg_localOrigin.x, origin.y - gg_localOrigin.y);
				const bool fresh = !gg_localLive || std::abs(shift.x) >= N || std::abs(shift.y) >= N;
				const int tgt = 1 - gg_localCur;
				const float dt = fresh ? 0.0f : std::max(0.0f, std::min(0.05f, gg_now - gg_localTime));
				cb.xOceanLocalIdx = XMINT4(device->GetDescriptorIndex(&gg_localState[tgt], SubresourceType::SRV),
					fresh ? -1 : device->GetDescriptorIndex(&gg_localState[gg_localCur], SubresourceType::SRV), 0, fresh ? 1 : 0);
				cb.xOceanLocal = XMFLOAT4(origin.x * texel, origin.y * texel, 1.0f / (N * texel), 1.0f / N);
				cb.xOceanLocalPrev = XMFLOAT4(gg_localOrigin.x * texel, gg_localOrigin.y * texel, 1.0f / (N * texel), 0);
				cb.xOceanLocalShape = XMFLOAT4(texel, std::min(1.0f, std::max(0.0f, gg_ocean_local_calm)), std::max(0.0f, gg_ocean_local_foam), 16.0f);
				const uint32_t count = (uint32_t)std::min(gg_dist.size(), (size_t)GG_OCEAN_LOCAL_MAX);
				cb.xOceanLocalStep = XMINT4(fresh ? 0 : shift.x, fresh ? 0 : shift.y, N, (int)count);
				// the step kept stable: the speed under half a texel a step at the longest step
				const float speed = std::min(std::max(1.0f, gg_ocean_local_speed), 0.5f * texel / 0.05f);
				cb.xOceanLocalPhys = XMFLOAT4(speed, std::max(0.0f, gg_ocean_local_damp), std::min(std::max(0.0f, gg_ocean_local_spring), 200.0f), dt);
				for (uint32_t i = 0; i < count; ++i)
				{
					XMFLOAT4 d = gg_dist[i];
					d.z = std::min(std::max(d.z, texel), 0.45f * N * texel);
					d.w = std::min(std::max(d.w, -200.0f), 200.0f);
					cb.xOceanLocalDist[i] = d;
				}
				gg_localOrigin = origin;
				gg_localTime = gg_now;
				gg_localLive = true;
				gg_local_step = true;
				std::scoped_lock lck(gg_local_lock);
				gg_local_stats.live = 1;
				gg_local_stats.steps++;
				gg_local_stats.last_count = count;
				gg_local_stats.x0 = cb.xOceanLocal.x;
				gg_local_stats.z0 = cb.xOceanLocal.y;
				gg_local_stats.dt = dt;
			}
			else
			{
				gg_localLive = false;
				std::scoped_lock lck(gg_local_lock);
				gg_local_stats.live = 0;
				gg_local_stats.last_count = 0;
			}
		}

		device->Barrier(GPUBarrier::Buffer(&constantBuffer, ResourceState::CONSTANT_BUFFER, ResourceState::COPY_DST), cmd);
		device->UpdateBuffer(&constantBuffer, &cb, cmd);
		device->Barrier(GPUBarrier::Buffer(&constantBuffer, ResourceState::COPY_DST, ResourceState::CONSTANT_BUFFER), cmd);

		device->BindConstantBuffer(&constantBuffer, CB_GETBINDSLOT(OceanCB), cmd);

		// ---------------------------- H(0) -> H(t), D(x, t), D(y, t) --------------------------------

		device->BindComputeShader(&updateSpectrumCS, cmd);

		// Buffers
		const GPUResource* cs0_srvs[2] = {
			&buffer_Float2_H0,
			&buffer_Float_Omega
		};
		device->BindResources(cs0_srvs, 0, arraysize(cs0_srvs), cmd);

		const GPUResource* cs0_uavs[1] = { &buffer_Float2_Ht };
		device->BindUAVs(cs0_uavs, 0, arraysize(cs0_uavs), cmd);

		uint32_t group_count_x = (params.dmap_dim + OCEAN_COMPUTE_TILESIZE - 1) / OCEAN_COMPUTE_TILESIZE;
		uint32_t group_count_y = (params.dmap_dim + OCEAN_COMPUTE_TILESIZE - 1) / OCEAN_COMPUTE_TILESIZE;
		device->Dispatch(group_count_x, group_count_y, 1, cmd);
		device->Barrier(GPUBarrier::Memory(), cmd);



		// ------------------------------------ Perform FFT -------------------------------------------
		wi::fftgenerator::fft_512x512_c2c(buffer_Float_Dxyz, buffer_Float_Dxyz, buffer_Float2_Ht, cmd);



		device->BindConstantBuffer(&constantBuffer, CB_GETBINDSLOT(OceanCB), cmd);

		GPUBarrier barriers[] = {
			GPUBarrier::Image(&displacementMap, displacementMap.desc.layout, ResourceState::UNORDERED_ACCESS),
			GPUBarrier::Image(&gradientMap, gradientMap.desc.layout, ResourceState::UNORDERED_ACCESS),
		};
		device->Barrier(barriers, arraysize(barriers), cmd);

		// Update displacement map:
		device->BindComputeShader(&updateDisplacementMapCS, cmd);
		device->BindUAV(&displacementMap, 0, cmd);
		device->BindResource(&buffer_Float_Dxyz, 0, cmd);
		device->Dispatch(
			(params.dmap_dim + OCEAN_COMPUTE_TILESIZE - 1) / OCEAN_COMPUTE_TILESIZE,
			(params.dmap_dim + OCEAN_COMPUTE_TILESIZE - 1) / OCEAN_COMPUTE_TILESIZE,
			1,
			cmd
		);
		device->Barrier(GPUBarrier::Image(&displacementMap, ResourceState::UNORDERED_ACCESS, displacementMap.desc.layout), cmd);

		// Update gradient map:
		device->BindComputeShader(&updateGradientFoldingCS, cmd);
		device->BindUAV(&gradientMap, 0, cmd);
		device->BindResource(&displacementMap, 0, cmd);
		device->Dispatch(
			(params.dmap_dim + OCEAN_COMPUTE_TILESIZE - 1) / OCEAN_COMPUTE_TILESIZE,
			(params.dmap_dim + OCEAN_COMPUTE_TILESIZE - 1) / OCEAN_COMPUTE_TILESIZE,
			1,
			cmd
		);
		device->Barrier(GPUBarrier::Image(&gradientMap, ResourceState::UNORDERED_ACCESS, gradientMap.desc.layout), cmd);

		wi::renderer::GenerateMipChain(gradientMap, wi::renderer::MIPGENFILTER_LINEAR, cmd);

		// GG: the displacement's mips, for the surface grid (gg_ocean_geomlod); the gradients above read its finest level
		if (gg_ocean_geomlod >= 0)
			wi::renderer::GenerateMipChain(displacementMap, wi::renderer::MIPGENFILTER_LINEAR, cmd);

		// GG (#296): the local wave layer stepped into the other state, which the surface reads this frame
		if (gg_local_step)
		{
			const int tgt = 1 - gg_localCur;
			device->BindConstantBuffer(&constantBuffer, CB_GETBINDSLOT(OceanCB), cmd);
			device->BindComputeShader(&ggLocalWaveCS, cmd);
			device->Barrier(GPUBarrier::Image(&gg_localState[tgt], gg_localState[tgt].desc.layout, ResourceState::UNORDERED_ACCESS), cmd);
			device->BindResource(&gg_localState[gg_localCur], 0, cmd);
			device->BindUAV(&gg_localState[tgt], 0, cmd);
			device->Dispatch(GG_OCEAN_LOCAL_SIZE / OCEAN_COMPUTE_TILESIZE, GG_OCEAN_LOCAL_SIZE / OCEAN_COMPUTE_TILESIZE, 1, cmd);
			device->Barrier(GPUBarrier::Image(&gg_localState[tgt], ResourceState::UNORDERED_ACCESS, gg_localState[tgt].desc.layout), cmd);
			gg_localCur = tgt;
		}

		if (gg_keep && !gg_before)
			gg_copyprev();

		device->EventEnd(cmd);
	}

	void Ocean::CopyDisplacementMapReadback(wi::graphics::CommandList cmd) const
	{
		if (gg_readback_keepalive == 0)
			return; // GG: nothing has asked for wave heights lately
		gg_readback_keepalive--;
		GraphicsDevice* device = wi::graphics::GetDevice();
		device->EventBegin("Ocean Readback Copy", cmd);
		device->CopyTexture(&displacementMap_readback[displacement_readback_index], 0, 0, 0, 0, 0, &displacementMap, 0, 0, cmd); // GG: its finest level (the map has mips)
		displacement_readback_valid[displacement_readback_index] = true;
		displacement_readback_index = (displacement_readback_index + 1) % device->GetBufferCount();
		device->EventEnd(cmd);
	}

	void Ocean::RenderForOcclusionTest(const CameraComponent& camera, CommandList cmd) const
	{
		GraphicsDevice* device = wi::graphics::GetDevice();

		device->EventBegin("Ocean Occlusion Test", cmd);

		constexpr uint2 dim = uint2(80, 45);
		constexpr uint index_count = dim.x * dim.y * 6;
		constexpr uint64_t indexbuffer_required_size = index_count * sizeof(uint16_t);
		static std::mutex locker;
		locker.lock(); // in case two threads draw the ocean the same time, index buffer creation must be locked
		if (indexBuffer_occlusionTest.GetDesc().size != indexbuffer_required_size)
		{
			wi::vector<uint16_t> index_data(index_count);
			size_t counter = 0;
			for (uint16_t x = 0; x < dim.x - 1; x++)
			{
				for (uint16_t y = 0; y < dim.y - 1; y++)
				{
					uint16_t lowerLeft = x + y * dim.x;
					uint16_t lowerRight = (x + 1) + y * dim.x;
					uint16_t topLeft = x + (y + 1) * dim.x;
					uint16_t topRight = (x + 1) + (y + 1) * dim.x;

					index_data[counter++] = topLeft;
					index_data[counter++] = lowerLeft;
					index_data[counter++] = lowerRight;

					index_data[counter++] = topLeft;
					index_data[counter++] = lowerRight;
					index_data[counter++] = topRight;
				}
			}

			GPUBufferDesc desc;
			desc.bind_flags = BindFlag::INDEX_BUFFER;
			desc.size = indexbuffer_required_size;
			device->CreateBuffer(&desc, index_data.data(), &indexBuffer_occlusionTest);
			device->SetName(&indexBuffer_occlusionTest, "Ocean::indexBuffer_occlusionTest");
		}
		locker.unlock();

		device->BindPipelineState(&PSO_occlusionTest, cmd);

		OceanCB cb = GetOceanCBAtDim(params, dim);
		device->BindDynamicConstantBuffer(cb, CB_GETBINDSLOT(OceanCB), cmd);

		device->BindResource(&displacementMap, 0, cmd);
		device->BindResource(&displacementMap, 3, cmd); // GG: the surface shader's last frame's displacement (no move here)

		device->BindIndexBuffer(&indexBuffer_occlusionTest, IndexBufferFormat::UINT16, 0, cmd);

		device->DrawIndexed(index_count, 0, 0, cmd);

		device->EventEnd(cmd);
	}

	void Ocean::Render(const CameraComponent& camera, CommandList cmd) const
	{
		GraphicsDevice* device = wi::graphics::GetDevice();

		device->EventBegin("Ocean Rendering", cmd);

		bool wire = wi::renderer::IsWireRender();

		if (wire)
		{
			device->BindPipelineState(&PSO_wire, cmd);
		}
		else
		{
			device->BindPipelineState(&PSO, cmd);
		}

		const uint2 dim = uint2(160 * params.surfaceDetail, 90 * params.surfaceDetail);
		const uint index_count = dim.x * dim.y * 6;
		const uint64_t indexbuffer_required_size = index_count * sizeof(uint32_t);
		static std::mutex locker;
		locker.lock(); // in case two threads draw the ocean the same time, index buffer creation must be locked
		if (indexBuffer.GetDesc().size != indexbuffer_required_size)
		{
			wi::vector<uint32_t> index_data(index_count);
			size_t counter = 0;
			for (uint32_t x = 0; x < dim.x - 1; x++)
			{
				for (uint32_t y = 0; y < dim.y - 1; y++)
				{
					uint32_t lowerLeft = x + y * dim.x;
					uint32_t lowerRight = (x + 1) + y * dim.x;
					uint32_t topLeft = x + (y + 1) * dim.x;
					uint32_t topRight = (x + 1) + (y + 1) * dim.x;

					index_data[counter++] = topLeft;
					index_data[counter++] = lowerLeft;
					index_data[counter++] = lowerRight;

					index_data[counter++] = topLeft;
					index_data[counter++] = lowerRight;
					index_data[counter++] = topRight;
				}
			}

			GPUBufferDesc desc;
			desc.bind_flags = BindFlag::INDEX_BUFFER;
			desc.size = indexbuffer_required_size;
			device->CreateBuffer(&desc, index_data.data(), &indexBuffer);
			device->SetName(&indexBuffer, "Ocean::indexBuffer");
		}
		locker.unlock();

		device->BindConstantBuffer(&constantBuffer, CB_GETBINDSLOT(OceanCB), cmd);

		device->BindResource(&displacementMap, 0, cmd);
		device->BindResource(&gradientMap, 1, cmd);
		device->BindResource(&gg_perlinTex, 4, cmd); // GG (#316)
		device->BindResource(gg_ocean_wavemotion != 0 && gg_displacementMapPrev.IsValid() ? &gg_displacementMapPrev : &displacementMap, 3, cmd); // GG: #283
		if (shoreHeightMap != nullptr && shoreHeightMap->IsValid())
		{
			device->BindResource(shoreHeightMap, 2, cmd); // GG: Ocean::SetShoreHeightMap
		}

		device->BindIndexBuffer(&indexBuffer, IndexBufferFormat::UINT32, 0, cmd);

		device->DrawIndexed(index_count, 0, 0, cmd);

		device->EventEnd(cmd);
	}


	void Ocean::SetShoreHeightMap(const Texture* heightMap, float minX, float minZ, float size, float shoreDepth)
	{
		shoreHeightMap = heightMap;
		shoreMapParams = XMFLOAT4(minX, minZ, heightMap ? size : 0.0f, std::max(1.0f, shoreDepth));
	}

	void Ocean::Initialize()
	{
		wi::Timer timer;

		RasterizerState ras_desc;
		ras_desc.fill_mode = FillMode::SOLID;
		ras_desc.cull_mode = CullMode::NONE;
		ras_desc.front_counter_clockwise = false;
		ras_desc.depth_bias = 0;
		ras_desc.slope_scaled_depth_bias = 0.0f;
		ras_desc.depth_bias_clamp = 0.0f;
		ras_desc.depth_clip_enable = true;
		ras_desc.multisample_enable = false;
		ras_desc.antialiased_line_enable = false;

		rasterizerState = ras_desc;

		ras_desc.fill_mode = FillMode::WIREFRAME;
		wireRS = ras_desc;

		DepthStencilState depth_desc;
		depth_desc.depth_enable = true;
		depth_desc.depth_write_mask = DepthWriteMask::ALL;
		depth_desc.depth_func = ComparisonFunc::GREATER;
		depth_desc.stencil_enable = false;
		depthStencilState = depth_desc;

		depth_desc.depth_write_mask = DepthWriteMask::ZERO;
		depthStencilState_occlusionTest = depth_desc;

		BlendState blend_desc;
		blend_desc.alpha_to_coverage_enable = false;
		blend_desc.independent_blend_enable = false;
		blend_desc.render_target[0].blend_enable = true;
		blend_desc.render_target[0].src_blend = Blend::SRC_ALPHA;
		blend_desc.render_target[0].dest_blend = Blend::INV_SRC_ALPHA;
		blend_desc.render_target[0].blend_op = BlendOp::ADD;
		blend_desc.render_target[0].src_blend_alpha = Blend::ONE;
		blend_desc.render_target[0].dest_blend_alpha = Blend::ZERO;
		blend_desc.render_target[0].blend_op_alpha = BlendOp::ADD;
		blend_desc.render_target[0].render_target_write_mask = ColorWrite::ENABLE_ALL;
		blendState = blend_desc;

		blend_desc.render_target[0].blend_enable = false;
		blend_desc.render_target[0].render_target_write_mask = ColorWrite::DISABLE; // Janos 810308b4: it only counts pixels
		blendState_occlusionTest = blend_desc;


		static wi::eventhandler::Handle handle = wi::eventhandler::Subscribe(wi::eventhandler::EVENT_RELOAD_SHADERS, [](uint64_t userdata) { LoadShaders(); wi::fftgenerator::LoadShaders(); });

		LoadShaders();
		wi::fftgenerator::LoadShaders();

		// GG (#316): the noise the far sea can take its slopes from, as Wicked makes it (3cffab68)
		{
			TextureDesc desc;
			desc.bind_flags = BindFlag::SHADER_RESOURCE;
			desc.width = 64;
			desc.height = 64;
			desc.mip_levels = 7;
			desc.format = Format::R16G16B16A16_FLOAT;
			const uint32_t data_stride = GetFormatStride(desc.format);
			SubresourceData initdata[7] = {};
			const uint8_t* src = perlin;
			for (uint32_t mip = 0; mip < desc.mip_levels; ++mip)
			{
				const uint32_t w = std::max(1u, desc.width >> mip), h = std::max(1u, desc.height >> mip);
				initdata[mip].data_ptr = src;
				initdata[mip].row_pitch = w * data_stride;
				src += w * h * data_stride;
			}
			GraphicsDevice* device = GetDevice();
			device->CreateTexture(&desc, initdata, &gg_perlinTex);
			device->SetName(&gg_perlinTex, "ocean_internal::gg_perlinTex");
		}

		wilog("wi::Ocean Initialized (%d ms)", (int)std::round(timer.elapsed()));
	}

	const Texture* Ocean::getDisplacementMap() const
	{
		return &displacementMap;
	}

	const Texture* Ocean::getGradientMap() const
	{
		return &gradientMap;
	}

}
