#ifndef GG_MOTIONBLUR_HF
#define GG_MOTIONBLUR_HF
// GG (#338): the motion blur's velocity in pixels at a place on the screen. With objects alone (motionblur_gg_objects) it is the
// surface's own: the velocity less what the camera's move gives a still surface at that depth, so a turn of the head blurs nothing
// and a rotor or a passing car does. The first person gun has none, and a sway of a pixel or two (leaves, grass) is left out

// the first person gun's pixels: nearer than the scene's depth without it (motionblur_gg_noweapon, a bindless texture's index + 1)
bool gg_motionblur_is_gun(float2 uv)
{
	const uint noweapon = asuint(motionblur_gg_noweapon);
	if (noweapon == 0)
		return false;
	const float z = texture_depth.SampleLevel(sampler_point_clamp, uv, 0);
	return z > 0 && compute_lineardepth(z) < bindless_textures_float[descriptor_index(noweapon - 1)].SampleLevel(sampler_point_clamp, uv, 0) * GetCamera().z_far * 0.995;
}

float2 gg_motionblur_velocity(float2 uv)
{
	float2 velocity = texture_velocity.SampleLevel(sampler_point_clamp, uv, 0).xy;
	[branch]
	if (motionblur_gg_objects > 0)
	{
		if (gg_motionblur_is_gun(uv))
			return 0;
		const float2 clipspace = uv_to_clipspace(uv);
		const float z = texture_depth.SampleLevel(sampler_point_clamp, uv, 0);
		float4 prev = mul(GetCamera().reprojection, float4(clipspace, z, 1)) * compute_lineardepth(z);
		if (prev.w <= 0)
			return 0;
		prev.xy /= prev.w;
		velocity -= ((prev.xy - GetCamera().temporalaa_jitter_prev) - (clipspace - GetCamera().temporalaa_jitter)) * float2(0.5, -0.5);
		velocity *= float2(postprocess.resolution);
		const float moved = length(velocity);
		velocity *= smoothstep(1.5, 4.0, moved) * motionblur_strength;
		// (no longer than the tiles beside this one reach)
		const float len = length(velocity);
		return len > MOTIONBLUR_TILESIZE * 2 ? velocity * (MOTIONBLUR_TILESIZE * 2 / len) : velocity;
	}
	return velocity * float2(postprocess.resolution) * motionblur_strength;
}
#endif // GG_MOTIONBLUR_HF
