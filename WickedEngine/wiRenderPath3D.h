#pragma once
#include "wiRenderPath2D.h"
#include "wiRenderer.h"
#include "wiGraphicsDevice.h"
#include "wiResourceManager.h"
#include "wiScene.h"
#include "wiUnorderedMap.h"

namespace wi
{
	// GG (2026-11-18): the display-size FSR targets kept through the render path's rebuilds (1, see DeleteGPUResources) or
	// released with the rest as before (0, harness SET_FSRKEEP, for finding the stale reader)
	extern int gg_fsr_keep_targets;
	// GG (2026-11-18): the planar reflection camera's AO index a white texture (1) instead of -1 (0, as before): the object shader's
	// AO read is where nine page faults read the released FSR target (harness SET_REFLAOWHITE)
	extern int gg_refl_ao_white;
	// GG (2026-11-18): the sea for FSR 3.1 and the TAA: 1 its own motion written into the velocity buffer as it is drawn (it
	// carried the seabed's), 2 drawn before the pre-alpha copy, so FSR's reactive mask leaves it out; 3 both (harness SET_OCEANFSR)
	extern int gg_ocean_fsr;

	class RenderPath3D : public RenderPath2D
	{
	public:
		enum AO
		{
			AO_DISABLED,	// no ambient occlusion
			AO_SSAO,		// simple brute force screen space ambient occlusion
			AO_HBAO,		// horizon based screen space ambient occlusion
			AO_MSAO,		// multi scale screen space ambient occlusion
			AO_RTAO,		// ray traced ambient occlusion
			// Don't alter order! (bound to lua manually)
		};
		enum class FSR2_Preset
		{
			// Guidelines: https://github.com/GPUOpen-Effects/FidelityFX-FSR2#scaling-modes
			Quality,
			Balanced,
			Performance,
			Ultra_Performance,
		};
	private:
		float exposure = 1.0f;
		// GGMAX 2.94d: frame counter for the VT tile-request round-trip cadence
		// (wi::terrain::gg_vt_writeback_interval). Per render path, starts at 0 so the
		// first frame after a load always runs the round trip.
		mutable uint32_t gg_vt_writeback_counter = 0;   // mutable: Render() is const
		float brightness = 0.0f;
		float contrast = 1.0f;
		float saturation = 1.0f;
		float bloomThreshold = 1.0f;
		float bloomStrength = 1.0f;
		float bloomRadius = 0.0f; // wider halos from the bloom's two widest mips, 0 none
		float bloomCap = 10.0f; // the brightest a pixel counts for in the bloom
		bool bloomBeforeExposure = false; // the bloom's threshold and cap taken before the exposure, as GameGuru MAX's DX11 build
		float gg_bloomScreenCap = 0.0f; // GG: the most a pixel adds to the bloom after the exposure and strength, 0 none (Lua SetBloom)
		// the screen-space lens flare from the image's bright spots, off as before
		bool screenLensFlareEnabled = false;
		float screenLensFlareThreshold = 4.0f;
		float screenLensFlareIntensity = 0.1f;
		float screenLensFlareSpacing = 0.35f;
		float screenLensFlareHalo = 0.45f;
		bool screenLensFlareNoSky = true;
		float screenLensFlareCap = 200.0f;
		bool screenLensFlareFollowBloom = false; // the bloom's threshold and cap in place of its own
		// rain on the lens after the tone map (Postprocess_LensRain), off at amount 0; its clock runs in Update and holds
		// while paused
		float lensRainAmount = 0.0f;
		float lensRainSize = 0.03f;
		XMFLOAT2 lensRainFlow = XMFLOAT2(0.0f, 0.1f);
		float lensRainSlide = 0.3f;
		float lensRainRefraction = 0.5f;
		float lensRainFog = 0.0f;
		float lensRainTime = 0.0f;
		bool lensRainPaused = false;
		float motionBlurStrength = 100.0f;
		float dofStrength = 10.0f;
		float sharpenFilterAmount = 0.28f;
		float outlineThreshold = 0.2f;
		float outlineThickness = 1.0f;
		XMFLOAT4 outlineColor = XMFLOAT4(0, 0, 0, 1);
		float aoRange = 1.0f;
		uint32_t aoSampleCount = 16;
		float aoPower = 1.0f;
		float chromaticAberrationAmount = 2.0f;
		uint32_t screenSpaceShadowSampleCount = 16;
		float screenSpaceShadowRange = 1;
		float eyeadaptionKey = 0.115f;
		float eyeadaptionRate = 1;
		float gg_eyeadaptionExposureMin = 0; // GG: the adapted exposure's floor and ceiling, 0 none
		float gg_eyeadaptionExposureMax = 0;
		float fsrSharpness = 1.0f;
		float fsr2Sharpness = 0.5f;
		float lightShaftsStrength = 0.5f;
		float lightShaftsFadeSpeed = 3.0f;
		float raytracedDiffuseRange = 10;
		float raytracedReflectionsRange = 10000.0f;
		float reflectionRoughnessCutoff = 0.6f;
		float ssgiDepthRejection = 8;
		float ssgiUnitsPerMetre = 1;	// GG: the world's units in a metre (GameGuru 39.37)
		float ssgiLightThreshold = 1;	// GG: the brightness a pixel must pass to give light (stock 1)
		float ssgiStrength = 1;			// GG: the result scaled
		bool ssgiSkyLight = true;		// GG: whether the sky on screen gives light (stock yes)
		float ssgiLightCap = 1000;		// GG: the brightest light a pixel gives (stock 1000)
		wi::renderer::Tonemap tonemap = wi::renderer::Tonemap::ACES;
		float hdr_calibration = 1;
		wi::renderer::PostProcessQuality raytracedDiffuseQuality = wi::renderer::PostProcessQuality::Medium;
		wi::renderer::PostProcessQuality raytracedReflectionsQuality = wi::renderer::PostProcessQuality::Medium;
		wi::renderer::PostProcessQuality ssrQuality = wi::renderer::PostProcessQuality::Medium;

		AO ao = AO_DISABLED;
		bool fxaaEnabled = false;
		bool ssrEnabled = false;
		bool ssgiEnabled = false;
		bool raytracedReflectionsEnabled = false;
		bool raytracedDiffuseEnabled = false;
		bool reflectionsEnabled = true;
		bool shadowsEnabled = true;
		bool bloomEnabled = true;
		bool colorGradingEnabled = true;
		bool volumeLightsEnabled = true;
		bool lightShaftsEnabled = false;
		bool lensFlareEnabled = true;
		bool motionBlurEnabled = false;
		bool depthOfFieldEnabled = true;
		bool eyeAdaptionEnabled = false;
		bool sharpenFilterEnabled = false;
		bool outlineEnabled = false;
		bool chromaticAberrationEnabled = false;
		bool ditherEnabled = true;
		bool occlusionCullingEnabled = true;
		bool sceneUpdateEnabled = true;
		bool fsrEnabled = false;
		bool fsr2Enabled = false;
		bool mesh_blend = true;
		bool crtFilterEnabled = false;

		mutable bool first_frame = true;
		uint64_t gg_rp_rebuild_frame = ~0ull;
		mutable bool prerender_happened = false;

		void RenderCameraComponents(wi::jobsystem::context& ctx) const;

	public:
		wi::graphics::Texture rtMain;
		wi::graphics::Texture rtMain_render; // can be MSAA
		wi::graphics::Texture rtPrimitiveID;
		wi::graphics::Texture rtPrimitiveID_render; // can be MSAA
		// GGMAX 3.77: prepass RT1. Real post-projection depth for draws that cannot emit a
		// PrimitiveID (the GG customDraw passes). 0 = nobody wrote here. See visibility_resolveCS.
		wi::graphics::Texture rtCustomDepth;
		// GG: prepass RT2, the GG draws' own motion: how far a pixel's surface was in world x and z last frame from where it
		// is now (the trees' sway), 0 where none drew; made with rtVelocity, read by visibility_velocityCS
		wi::graphics::Texture rtCustomMotion;
		wi::graphics::Texture rtVelocity; // optional R16G16_FLOAT
		wi::graphics::Texture rtReflection; // contains the scene rendered for planar reflections, MSAA
		wi::graphics::Texture rtReflection_resolved; // contains the scene rendered for planar reflections, single sample
		// GGMAX 3.90: ping-pong target for Water Reflection Blur. Created beside
		// rtReflection_resolved in setReflectionsEnabled so it always tracks the 3.89 size, and
		// given the SAME lifetime - deliberately NOT added to DeleteGPUResources and NOT cleared
		// by the off-branch, because rtReflection_resolved is not either. Matching it is what
		// keeps the two from diverging on a resize path.
		wi::graphics::Texture rtReflection_blur_tmp;
		wi::graphics::Texture rtRaytracedDiffuse; // raytraced diffuse screen space texture
		wi::graphics::Texture rtSSR; // standard screen-space reflection results
		wi::graphics::Texture rtSSGI; // standard screen-space GI results
		wi::graphics::Texture rtSceneCopy; // contains the rendered scene that can be fed into transparent pass for distortion effect
		wi::graphics::Texture rtSceneCopy_tmp; // temporary for gaussian mipchain
		wi::graphics::Texture rtWaterRipple; // water ripple sprite normal maps are rendered into this
		wi::graphics::Texture rtParticleDistortion_render; // contains distortive particles (can be MSAA)
		wi::graphics::Texture rtParticleDistortion; // contains distortive particles
		wi::graphics::Texture rtParticleHalf; // GG: the particles drawn at half resolution (colour premultiplied, alpha the scene showing through)
		wi::graphics::Texture rtParticleFull; // GG: the full resolution soft particles drawn apart while the TAA is on, as rtParticleHalf
		mutable bool gg_particlesFullDrawn = false; // GG: this frame's, for the composite after the TAA
		mutable bool gg_particlesHalfDeferred = false;
		mutable int gg_dotsRoute = 0; // GG: this frame's customDraw_Unjittered (wi::renderer::gg_dots_route_this_frame)
		mutable bool gg_particlesHalfDrawn = false; // GG: rtParticleHalf drawn this frame (else it holds an older frame's)
		wi::graphics::Texture rtVolumetricLights; // contains the volumetric light results
		// GG: the volumetric light results averaged over frames (wi::renderer::GG_VolumetricTemporal), this frame's and the
		// last's in turn; the index of this frame's and whether the other holds a frame yet
		wi::graphics::Texture rtVolumetricLightsTemporal[2];
		mutable int gg_volumetricTemporalIndex = 0;
		mutable bool gg_volumetricHistoryValid = false;
		// GG: unaveraged, the target blurred by depth into rtVolumetricLightsTemporal[1] (gg_volumetric_unaveraged_blur)
		mutable bool gg_volumetricBlurred = false;
		// GG: GameGuru's draw into the volumetric pass in a target of its own (wi::renderer::gg_volumetric_extra_own_target)
		// and its two averaged frames; the index of this frame's, whether the other holds a frame yet, and whether it was
		// drawn this frame
		wi::graphics::Texture rtVolumetricExtra;
		wi::graphics::Texture rtVolumetricExtraTemporal[2];
		mutable int gg_volumetricExtraTemporalIndex = 0;
		mutable bool gg_volumetricExtraHistoryValid = false;
		mutable bool gg_volumetricExtraDrawn = false;
		mutable bool gg_volumetricGridMade = false; // GG: customDraw_VolumetricsGrid's first pass ran this frame
		// GG: with the volumetric lights drawn after FSR, their glow on the upscaled picture weighted by depth this frame [2]
		// and averaged over frames [0], [1] in turn; the index of this frame's and whether the other holds a frame yet
		mutable wi::graphics::Texture gg_rtShaftsDisplay[3];
		// GG: the AO averaged over frames on a jittered frame (wi::renderer::gg_ao_temporal), this frame's and the last's in turn
		mutable wi::graphics::Texture gg_rtAOTemporal[2];
		mutable int gg_aoTemporalIndex = 0;
		mutable bool gg_aoHistoryValid = false;
		mutable bool gg_aoTemporalThisFrame = false;
		mutable int gg_shaftsDisplayIndex = 0;
		mutable bool gg_shaftsDisplayValid = false;
		wi::graphics::Texture rtBloom; // contains the bright parts of the image + mipchain
		wi::graphics::Texture rtBloom_tmp; // temporary for bloom downsampling
		wi::graphics::Texture rtAO; // full res AO
		wi::graphics::Texture rtShadow; // raytraced shadows mask
		wi::graphics::Texture rtSun[3]; // 0: sun render target used for lightshafts (can be MSAA), 1: radial blurred lightshafts
		wi::graphics::Texture rtSun_resolved; // sun render target, but the resolved version if MSAA is enabled
		wi::graphics::Texture rtGUIBlurredBackground[3];	// downsampled, gaussian blurred scene for GUI
		wi::graphics::Texture rtLensRainBlur[4];	// GG: the lens rain's fog: a quarter size blurred copy of the image and its temp, then a sixteenth size one
		wi::graphics::Texture rtShadingRate; // UINT8 shading rate per tile
		wi::graphics::Texture rtFSR[2]; // FSR upscaling result (full resolution LDR)
		wi::graphics::Texture rtOutlineSource; // linear depth but only the regions which have outline stencil

		wi::graphics::Texture rtPostprocess; // ping-pong with main scene RT in post-process chain

		wi::graphics::Texture depthBuffer_Main; // used for depth-testing, can be MSAA
		wi::graphics::Texture gg_depthBuffer_Occlusion; // GG: single sample, the objects' occlusion boxes tested against it when depthBuffer_Main is MSAA (wi::renderer::gg_occlusion_single_sample)
		wi::graphics::Texture depthBuffer_Copy; // used for shader resource, single sample
		wi::graphics::Texture depthBuffer_Copy1; // used for disocclusion check
		wi::graphics::Texture depthBuffer_Reflection; // used for reflection, MSAA
		wi::graphics::Texture depthBuffer_Reflection_resolved; // used for reflection, single sample
		wi::graphics::Texture rtLinearDepth; // linear depth result + mipchain (max filter)
		// GG: the AO's depth without the first person weapon (wi::renderer::gg_ao_noweapon_depth): the primitive IDs the prepass left
		// before the weapon's depth stamp, and the linear depth made from them; made when first needed. Whether this frame uses them,
		// decided at its start from the last frame's stamps (the prepass and the AO are recorded by jobs side by side)
		mutable wi::graphics::Texture gg_rtPrimitiveID_noweapons;
		mutable wi::graphics::Texture gg_rtLinearDepth_noweapons;
		mutable bool gg_ao_noweapons = false;
		wi::graphics::Texture reprojectedDepth; // prev frame depth reprojected into current, and downsampled for meshlet occlusion culling

		wi::graphics::Texture debugUAV; // debug UAV can be used by some shaders...
		wi::renderer::TiledLightResources tiledLightResources;
		wi::renderer::TiledLightResources tiledLightResources_planarReflection;
		wi::renderer::LuminanceResources luminanceResources;
		wi::renderer::SSAOResources ssaoResources;
		wi::renderer::MSAOResources msaoResources;
		wi::renderer::RTAOResources rtaoResources;
		wi::renderer::RTDiffuseResources rtdiffuseResources;
		wi::renderer::RTReflectionResources rtreflectionResources;
		wi::renderer::SSRResources ssrResources;
		wi::renderer::SSRResources gg_rt_ssrResources; // GG (#313): the screen's rays, for the traced reflections
		wi::renderer::SSGIResources ssgiResources;
		wi::renderer::RTShadowResources rtshadowResources;
		wi::renderer::ScreenSpaceShadowResources screenspaceshadowResources;
		wi::renderer::DepthOfFieldResources depthoffieldResources;
		// GG (#314): the focus blur (Lua SetFocusBlur), the depth of field of play: the lens's radius in world units (0 none), the
		// distance focused on (0 what stands at the middle of the picture) and nearer than what all stays sharp. The camera's own
		// depth of field (SetDepthOfField, the pause menu) goes before it. gg_focusblur_now is eased to the lens asked for
		float gg_focusblur = 0;
		float gg_focusblur_distance = 0;
		float gg_focusblur_near = 100;
		float gg_focusblur_now = 0;
		mutable bool gg_focusblur_first = true;
		bool gg_focusblur_keep = false; // its textures made: kept until the renderer is resized, as aiming switches it on and off
		bool gg_focusblur_draw = false; // this frame
		wi::renderer::MotionBlurResources motionblurResources;
		wi::renderer::AerialPerspectiveResources aerialperspectiveResources;
		wi::renderer::AerialPerspectiveResources aerialperspectiveResources_reflection;
		wi::renderer::VolumetricCloudResources volumetriccloudResources;
		wi::renderer::VolumetricCloudResources volumetriccloudResources_reflection;
		wi::renderer::BloomResources bloomResources;
		wi::renderer::ScreenLensFlareResources screenLensFlareResources;
		wi::renderer::SurfelGIResources surfelGIResources;
		wi::renderer::TemporalAAResources temporalAAResources;
		wi::renderer::VisibilityResources visibilityResources;
		wi::renderer::FSR2Resources fsr2Resources;
		wi::renderer::VXGIResources vxgiResources;
		wi::renderer::MeshBlendResources meshblendResources;

		wi::graphics::CommandList video_cmd;

		wi::graphics::Texture distortion_overlay; // optional full screen distortion from an asset

		mutable const wi::graphics::Texture* lastPostprocessRT = &rtPostprocess;
		// Post-processes are ping-ponged, this function helps to obtain the last postprocess render target that was written
		const wi::graphics::Texture* GetLastPostprocessRT() const
		{
			return lastPostprocessRT;
		}

		mutable float lightShaftsFadeFactor = 0.0f;

		virtual void RenderAO(wi::graphics::CommandList cmd) const;
		virtual void RenderSSR(wi::graphics::CommandList cmd) const;
		virtual void RenderSSGI(wi::graphics::CommandList cmd) const;
		virtual void RenderOutline(wi::graphics::CommandList cmd) const;
		virtual void RenderLightShafts(wi::graphics::CommandList cmd) const;
		virtual void RenderVolumetrics(wi::graphics::CommandList cmd) const;
		virtual void RenderSceneMIPChain(wi::graphics::CommandList cmd) const;
		virtual void RenderTransparents(wi::graphics::CommandList cmd) const;
		virtual void RenderPostprocessChain(wi::graphics::CommandList cmd) const;

		void DeleteGPUResources() override;
		void ResizeBuffers() override;

		wi::scene::CameraComponent* camera = &wi::scene::GetCamera();
		wi::scene::CameraComponent camera_previous;
		wi::scene::CameraComponent camera_reflection;
		wi::scene::CameraComponent camera_reflection_previous;

		wi::scene::Scene* scene = &wi::scene::GetScene();
		wi::renderer::Visibility visibility_main;
		wi::renderer::Visibility visibility_reflection;

		FrameCB frameCB = {};

		bool visibility_shading_in_compute = false;

		// Crop parameters in logical coordinates:
		float crop_left = 0;
		float crop_top = 0;
		float crop_right = 0;
		float crop_bottom = 0;
		wi::graphics::Rect GetScissorNativeResolution() const
		{
			wi::graphics::Rect scissor;
			scissor.left = int(LogicalToPhysical(crop_left));
			scissor.top = int(LogicalToPhysical(crop_top));
			scissor.right = int(GetPhysicalWidth() - LogicalToPhysical(crop_right));
			scissor.bottom = int(GetPhysicalHeight() - LogicalToPhysical(crop_bottom));
			return scissor;
		}
		wi::graphics::Rect GetScissorInternalResolution() const
		{
			wi::graphics::Rect scissor;
			scissor.left = int(LogicalToPhysical(crop_left) * resolutionScale);
			scissor.top = int(LogicalToPhysical(crop_top) * resolutionScale);
			scissor.right = int(GetInternalResolution().x - LogicalToPhysical(crop_right) * resolutionScale);
			scissor.bottom = int(GetInternalResolution().y - LogicalToPhysical(crop_bottom) * resolutionScale);
			return scissor;
		}

		const wi::graphics::Texture* GetDepthStencil() const override { return &depthBuffer_Main; }
		const wi::graphics::Texture* GetGUIBlurredBackground() const override { return &rtGUIBlurredBackground[2]; }

		constexpr float getExposure() const { return exposure; }
		constexpr float getHDRCalibration() const { return hdr_calibration; }
		constexpr float getBrightness() const { return brightness; }
		constexpr float getContrast() const { return contrast; }
		constexpr float getSaturation() const { return saturation; }
		constexpr float getBloomThreshold() const { return bloomThreshold; }
		constexpr float getBloomStrength() const { return bloomStrength; }
		constexpr float getBloomRadius() const { return bloomRadius; }
		constexpr float getBloomCap() const { return bloomCap; }
		constexpr float GG_getBloomScreenCap() const { return gg_bloomScreenCap; }
		constexpr bool getBloomBeforeExposure() const { return bloomBeforeExposure; }
		constexpr bool getScreenLensFlareEnabled() const { return screenLensFlareEnabled; }
		constexpr float getScreenLensFlareThreshold() const { return screenLensFlareThreshold; }
		constexpr float getScreenLensFlareIntensity() const { return screenLensFlareIntensity; }
		constexpr float getScreenLensFlareSpacing() const { return screenLensFlareSpacing; }
		constexpr float getScreenLensFlareHalo() const { return screenLensFlareHalo; }
		constexpr bool getScreenLensFlareNoSky() const { return screenLensFlareNoSky; }
		constexpr float getScreenLensFlareCap() const { return screenLensFlareCap; }
		constexpr bool getScreenLensFlareFollowBloom() const { return screenLensFlareFollowBloom; }
		constexpr float getLensRainAmount() const { return lensRainAmount; }
		constexpr float getLensRainSize() const { return lensRainSize; }
		constexpr XMFLOAT2 getLensRainFlow() const { return lensRainFlow; }
		constexpr float getLensRainSlide() const { return lensRainSlide; }
		constexpr float getLensRainRefraction() const { return lensRainRefraction; }
		constexpr float getLensRainFog() const { return lensRainFog; }
		constexpr bool getLensRainPaused() const { return lensRainPaused; }
		constexpr float getMotionBlurStrength() const { return motionBlurStrength; }
		constexpr float getDepthOfFieldStrength() const { return dofStrength; }
		constexpr float getSharpenFilterAmount() const { return sharpenFilterAmount; }
		constexpr float getOutlineThreshold() const { return outlineThreshold; }
		constexpr float getOutlineThickness() const { return outlineThickness; }
		constexpr XMFLOAT4 getOutlineColor() const { return outlineColor; }
		constexpr float getAORange() const { return aoRange; }
		constexpr uint32_t getAOSampleCount() const { return aoSampleCount; }
		constexpr float getAOPower() const { return aoPower; }
		constexpr float getChromaticAberrationAmount() const { return chromaticAberrationAmount; }
		constexpr uint32_t getScreenSpaceShadowSampleCount() const { return screenSpaceShadowSampleCount; }
		constexpr float getScreenSpaceShadowRange() const { return screenSpaceShadowRange; }
		constexpr float getEyeAdaptionKey() const { return eyeadaptionKey; }
		constexpr float getEyeAdaptionRate() const { return eyeadaptionRate; }
		constexpr float GG_getEyeAdaptionExposureMin() const { return gg_eyeadaptionExposureMin; }
		constexpr float GG_getEyeAdaptionExposureMax() const { return gg_eyeadaptionExposureMax; }
		constexpr float getFSRSharpness() const { return fsrSharpness; }
		constexpr float getFSR2Sharpness() const { return fsr2Sharpness; }
		constexpr float getLightShaftsStrength() const { return lightShaftsStrength; }
		constexpr float getLightShaftsFadeSpeed() const { return lightShaftsFadeSpeed; }
		constexpr float getRaytracedDiffuseRange() const { return raytracedDiffuseRange; }
		constexpr float getRaytracedReflectionsRange() const { return raytracedReflectionsRange; }
		constexpr float getReflectionRoughnessCutoff() const { return reflectionRoughnessCutoff; }
		constexpr float getSSGIDepthRejection() const { return ssgiDepthRejection; }
		constexpr float getSSGIUnitsPerMetre() const { return ssgiUnitsPerMetre; }
		constexpr float getSSGILightThreshold() const { return ssgiLightThreshold; }
		constexpr float getSSGIStrength() const { return ssgiStrength; }
		constexpr bool getSSGISkyLight() const { return ssgiSkyLight; }
		constexpr float getSSGILightCap() const { return ssgiLightCap; }
		constexpr wi::renderer::Tonemap getTonemap() const { return tonemap; }
		constexpr wi::renderer::PostProcessQuality getRaytracedDiffuseQuality() const { return raytracedDiffuseQuality; }
		constexpr wi::renderer::PostProcessQuality getRaytracedReflectionsQuality() const { return raytracedReflectionsQuality; }
		constexpr wi::renderer::PostProcessQuality getSSRQuality() const { return ssrQuality; }

		constexpr bool getAOEnabled() const { return ao != AO_DISABLED; }
		constexpr AO getAO() const { return ao; }
		constexpr bool getSSREnabled() const { return ssrEnabled; }
		constexpr bool getSSGIEnabled() const { return ssgiEnabled; }
		constexpr bool getRaytracedDiffuseEnabled() const { return raytracedDiffuseEnabled; }
		constexpr bool getRaytracedReflectionEnabled() const { return raytracedReflectionsEnabled; }
		constexpr bool getShadowsEnabled() const { return shadowsEnabled; }
		constexpr bool getReflectionsEnabled() const { return reflectionsEnabled; }
		constexpr bool getFXAAEnabled() const { return fxaaEnabled; }
		constexpr bool getBloomEnabled() const { return bloomEnabled; }
		constexpr bool getColorGradingEnabled() const { return colorGradingEnabled; }
		constexpr bool getVolumeLightsEnabled() const { return volumeLightsEnabled; }
		constexpr bool getLightShaftsEnabled() const { return lightShaftsEnabled; }
		constexpr bool getLensFlareEnabled() const { return lensFlareEnabled; }
		constexpr bool getMotionBlurEnabled() const { return motionBlurEnabled; }
		constexpr bool getDepthOfFieldEnabled() const { return depthOfFieldEnabled; }
		constexpr bool getEyeAdaptionEnabled() const { return eyeAdaptionEnabled; }
		constexpr bool getSharpenFilterEnabled() const { return sharpenFilterEnabled && getSharpenFilterAmount() > 0; }
		constexpr bool getCRTFilterEnabled() const { return crtFilterEnabled && getSharpenFilterAmount() > 0; }
		constexpr bool getOutlineEnabled() const { return outlineEnabled; }
		constexpr bool getChromaticAberrationEnabled() const { return chromaticAberrationEnabled; }
		constexpr bool getDitherEnabled() const { return ditherEnabled; }
		constexpr bool getOcclusionCullingEnabled() const { return occlusionCullingEnabled; }
		constexpr bool getSceneUpdateEnabled() const { return sceneUpdateEnabled; }
		constexpr bool getFSREnabled() const { return fsrEnabled; }
		constexpr bool getFSR2Enabled() const { return fsr2Enabled; }
		constexpr bool getVisibilityComputeShadingEnabled() const { return visibility_shading_in_compute; }
		constexpr bool getMeshBlendEnabled() const { return mesh_blend; }

		constexpr void setExposure(float value) { exposure = value; }
		constexpr void setHDRCalibration(float value) { hdr_calibration = value; }
		constexpr void setBrightness(float value) { brightness = value; }
		constexpr void setContrast(float value) { contrast = value; }
		constexpr void setSaturation(float value) { saturation = value; }
		constexpr void setBloomThreshold(float value) { bloomThreshold = value; }
		constexpr void setBloomStrength(float value) { bloomStrength = value; }
		constexpr void setBloomRadius(float value) { bloomRadius = value; }
		constexpr void setBloomCap(float value) { bloomCap = value; }
		constexpr void GG_setBloomScreenCap(float value) { gg_bloomScreenCap = value; }
		constexpr void setBloomBeforeExposure(bool value) { bloomBeforeExposure = value; }
		constexpr void setScreenLensFlareThreshold(float value) { screenLensFlareThreshold = value; }
		constexpr void setScreenLensFlareIntensity(float value) { screenLensFlareIntensity = value; }
		constexpr void setScreenLensFlareSpacing(float value) { screenLensFlareSpacing = value; }
		constexpr void setScreenLensFlareHalo(float value) { screenLensFlareHalo = value; }
		constexpr void setScreenLensFlareNoSky(bool value) { screenLensFlareNoSky = value; }
		constexpr void setScreenLensFlareCap(float value) { screenLensFlareCap = value; }
		constexpr void setScreenLensFlareFollowBloom(bool value) { screenLensFlareFollowBloom = value; }
		constexpr void setLensRainAmount(float value) { lensRainAmount = value; }
		constexpr void setLensRainSize(float value) { lensRainSize = value; }
		constexpr void setLensRainFlow(XMFLOAT2 value) { lensRainFlow = value; }
		constexpr void setLensRainSlide(float value) { lensRainSlide = value; }
		constexpr void setLensRainRefraction(float value) { lensRainRefraction = value; }
		constexpr void setLensRainFog(float value) { lensRainFog = value; }
		constexpr void setLensRainPaused(bool value) { lensRainPaused = value; }
		constexpr void setMotionBlurStrength(float value) { motionBlurStrength = value; }
		// GG (#12): a vignette over the scene, before the HUD (Compose): the share the edge goes to the tint (0 none), how far
		// from the middle in the screen's uv it reaches it (an ellipse, 0.71 the corners), the tint
		float gg_vignette_amount = 0.0f;
		bool gg_motionblur_objects = false; // GG (#338): the motion blur of what moves by itself alone, the first person gun left sharp
		float gg_vignette_radius = 0.8f;
		XMFLOAT3 gg_vignette_color = XMFLOAT3(0, 0, 0);
		constexpr void setDepthOfFieldStrength(float value) { dofStrength = value; }
		constexpr void setSharpenFilterAmount(float value) { sharpenFilterAmount = value; }
		constexpr void setOutlineThreshold(float value) { outlineThreshold = value; }
		constexpr void setOutlineThickness(float value) { outlineThickness = value; }
		constexpr void setOutlineColor(const XMFLOAT4& value) { outlineColor = value; }
		constexpr void setAORange(float value) { aoRange = value; }
		constexpr void setAOSampleCount(uint32_t value) { aoSampleCount = value; }
		constexpr void setAOPower(float value) { aoPower = value; }
		constexpr void setChromaticAberrationAmount(float value) { chromaticAberrationAmount = value; }
		constexpr void setScreenSpaceShadowSampleCount(uint32_t value) { screenSpaceShadowSampleCount = value; }
		constexpr void setScreenSpaceShadowRange(float value) { screenSpaceShadowRange = value; }
		constexpr void setEyeAdaptionKey(float value) { eyeadaptionKey = value; }
		constexpr void setEyeAdaptionRate(float value) { eyeadaptionRate = value; }
		constexpr void GG_setEyeAdaptionExposureLimits(float minimum, float maximum) { gg_eyeadaptionExposureMin = minimum; gg_eyeadaptionExposureMax = maximum; }
		constexpr void setFSRSharpness(float value) { fsrSharpness = value; }
		constexpr void setFSR2Sharpness(float value) { fsr2Sharpness = value; }
		constexpr void setLightShaftsStrength(float value) { lightShaftsStrength = value; }
		constexpr void setLightShaftsFadeSpeed(float value) { lightShaftsFadeSpeed = value; }
		constexpr void setRaytracedDiffuseRange(float value) { raytracedDiffuseRange = value; }
		constexpr void setRaytracedReflectionsRange(float value) { raytracedReflectionsRange = value; }
		constexpr void setReflectionRoughnessCutoff(float value) { reflectionRoughnessCutoff = value; }
		constexpr void setSSGIDepthRejection(float value) { ssgiDepthRejection = value; }
		constexpr void setSSGIUnitsPerMetre(float value) { ssgiUnitsPerMetre = value; }
		constexpr void setSSGILightThreshold(float value) { ssgiLightThreshold = value; }
		constexpr void setSSGIStrength(float value) { ssgiStrength = value; }
		constexpr void setSSGISkyLight(bool value) { ssgiSkyLight = value; }
		constexpr void setSSGILightCap(float value) { ssgiLightCap = value; }
		constexpr void setTonemap(wi::renderer::Tonemap value) { tonemap = value; }
		constexpr void setVisibilityComputeShadingEnabled(bool value) { visibility_shading_in_compute = value; }
		constexpr void setRaytracedDiffuseQuality(wi::renderer::PostProcessQuality value) { raytracedDiffuseQuality = value; }
		constexpr void setRaytracedReflectionsQuality(wi::renderer::PostProcessQuality value) { raytracedReflectionsQuality = value; }
		constexpr void setSSRQuality(wi::renderer::PostProcessQuality value) { ssrQuality = value; }

		void setAO(AO value);
		void setSSREnabled(bool value);
		void setSSGIEnabled(bool value);
		void setRaytracedReflectionsEnabled(bool value);
		void setRaytracedDiffuseEnabled(bool value);
		void setMotionBlurEnabled(bool value);
		void setDepthOfFieldEnabled(bool value);
		void setEyeAdaptionEnabled(bool value);
		void setReflectionsEnabled(bool value);
		void setBloomEnabled(bool value);
		void setScreenLensFlareEnabled(bool value);
		void setVolumeLightsEnabled(bool value);
		void setLightShaftsEnabled(bool value);
		// GGMAX 2026-08-08 (task #120): per-stage readback stats of the light-shaft chain
		// (rtSun[0] mask -> rtSun[2] downsample -> rtSun[1] blur) + fade/strength/sunDot.
		int GG_DumpSunChain(char* out, int outSize) const;
		void setOutlineEnabled(bool value);
		constexpr void setShadowsEnabled(bool value) { shadowsEnabled = value; }
		constexpr void setFXAAEnabled(bool value) { fxaaEnabled = value; }
		constexpr void setColorGradingEnabled(bool value) { colorGradingEnabled = value; }
		constexpr void setLensFlareEnabled(bool value) { lensFlareEnabled = value; }
		constexpr void setSharpenFilterEnabled(bool value) { sharpenFilterEnabled = value; }
		constexpr void setCRTFilterEnabled(bool value) { crtFilterEnabled = value; }
		constexpr void setChromaticAberrationEnabled(bool value) { chromaticAberrationEnabled = value; }
		constexpr void setDitherEnabled(bool value) { ditherEnabled = value; }
		constexpr void setOcclusionCullingEnabled(bool value) { occlusionCullingEnabled = value; }
		constexpr void setSceneUpdateEnabled(bool value) { sceneUpdateEnabled = value; }
		constexpr void setMeshBlendEnabled(bool value) { mesh_blend = value; }
		void setFSREnabled(bool value);
		void setFSR2Enabled(bool value);
		void setFSR2Preset(FSR2_Preset preset); // this will modify resolution scaling and sampler lod bias

		struct CustomPostprocess
		{
			std::string name = "CustomPostprocess";
			wi::graphics::Shader computeshader;
			XMFLOAT4 params0;
			XMFLOAT4 params1;
			enum class Stage
			{
				BeforeTonemap, // Before tonemap and bloom in HDR color space
				AfterTonemap // After tonemap, in display color space
			} stage = Stage::AfterTonemap;
		};
		wi::vector<CustomPostprocess> custom_post_processes;

		// Custom scene draw callbacks for game integration (called during render passes if non-null)
		void (*customDraw_Prepass)(const wi::primitive::Frustum*, wi::graphics::CommandList) = nullptr;
		void (*customDraw_Prepass_Reflections)(const wi::primitive::Frustum*, wi::graphics::CommandList) = nullptr;
		void (*customDraw_Opaque)(const wi::primitive::Frustum*, int mode, wi::graphics::CommandList) = nullptr;
		void (*customDraw_Transparent)(const wi::primitive::Frustum*, wi::graphics::CommandList) = nullptr;
		// GG: drawn without the camera's jitter after the TAA or FSR (wi::renderer::gg_dots_after_upscale), inside a render pass
		// on a target width x height: with the particles drawn apart for the TAA (depth null: the scene's depth is bound and
		// tested; the particles drawn after dim it), or on FSR's upscaled picture (depth the scene's at the render resolution,
		// for the shader to test: the picture has none; cover, when not null, the half resolution particles drawn this frame,
		// whose alpha is the share of the scene showing through them). The camera is the jittered one, so the jitter is known
		void (*customDraw_Unjittered)(const wi::scene::CameraComponent&, const wi::graphics::Texture* depth, const wi::graphics::Texture* cover, uint32_t width, uint32_t height, wi::graphics::CommandList) = nullptr;
		// GG: drawn into the planar reflection after its transparents, inside its render pass (the reflection's depth bound and
		// tested), with the mirrored camera and the target's size and sample count; true if it drew, and the engine then rebinds
		// its camera and state
		bool (*customDraw_Reflection)(const wi::scene::CameraComponent&, uint32_t width, uint32_t height, uint32_t sample_count, wi::graphics::CommandList) = nullptr;
		// GG: drawn into the volumetric lights' target after the volumetric lights, inside its render pass (half the render
		// resolution, its viewport bound, no depth attached), so it is averaged, upscaled and added with them; depth the scene's
		// at the render resolution (reversed, single sampled). Runs on frames wi::renderer::gg_volumetric_extra asks for it
		void (*customDraw_Volumetrics)(const wi::scene::CameraComponent&, const wi::graphics::Texture* depth, uint32_t width, uint32_t height, wi::graphics::CommandList) = nullptr;
		// GG: or that draw without the target (wi::renderer::gg_volumetric_extra_grid): pass 0 before the transparents, outside a
		// render pass (it makes its grid), pass 1 over the scene where the target would be added, inside its render pass at the
		// render resolution; the engine rebinds its state after each
		void (*customDraw_VolumetricsGrid)(int pass, const wi::scene::CameraComponent&, const wi::graphics::Texture* depth, uint32_t width, uint32_t height, wi::graphics::CommandList) = nullptr;
		// GGMAX 3.120: a stand-in water surface seen from BELOW, drawn in the ocean's slot (RenderTransparents) - before
		// the transparent scene, so transparents composite over it as they do over the live ocean. Called only while
		// the camera is below oceanParameters.waterHeight, inside its own render pass.
		void (*customDraw_WaterSurface)(const wi::primitive::Frustum*, wi::graphics::CommandList) = nullptr;
		void (*customDraw_Compose)(wi::graphics::CommandList) = nullptr;
		// Called after prepass render pass ends (outside any render pass), for virtual texture readback etc.
		void (*customDraw_AfterPrepass)(const wi::graphics::Texture&, uint32_t sampleCount, wi::graphics::CommandList) = nullptr;

		void PreUpdate() override;
		void Update(float dt) override;
		void PreRender() override;
		void Render() const override;
		void Compose(wi::graphics::CommandList cmd) const override;

		void Stop() override;
		void Start() override;

		// Creates screenshot of the render result and replaces background (sky) pixels with transparency
		wi::graphics::Texture CreateScreenshotWithAlphaBackground();

		// This is an identifier of RenderPath subtype that is used for lua binding.
		static constexpr const char* script_check_identifier = relative_path(__FILE__);
		const char* GetScriptBindingID() const override { return script_check_identifier; }
	};

}
