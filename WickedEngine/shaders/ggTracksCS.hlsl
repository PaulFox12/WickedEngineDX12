#include "globals.hlsli"
#include "ShaderInterop_Renderer.h"

// GG (#320): one stamp into the map of tracks and footprints round the camera (ggTracksHF.hlsli): a world unit a texel, wrapping, 128
// the ground as it was, under it pressed in, over it the soil pushed up beside. A stamp presses what isn't pressed deeper yet

PUSHCONSTANT(push, GGTracksPush);

RWTexture2D<unorm float> gg_map : register(u0);

inline float gg_hash(int2 c)
{
	uint h = (uint)c.x * 0x8da6b343u ^ (uint)c.y * 0xd8163841u;
	h ^= h >> 13;
	h *= 0x5bd1e995u;
	h ^= h >> 15;
	return (h & 0xFFFFu) / 65535.0;
}

[numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID)
{
	if (any(id.xy >= push.size))
		return;
	const int2 world = push.start + (int2)id.xy;
	const uint2 at = (uint2)world & (GG_TRACKS_MAP - 1);
	if (push.kind == GG_TRACK_CLEAR)
	{
		gg_map[at] = 128 / 255.0;
		return;
	}
	if (push.kind == GG_TRACK_RUBBER_CLEAR)
	{
		gg_map[at] = 0;
		return;
	}
	const float was = round(gg_map[at] * 255);
	if (push.kind == GG_TRACK_RUBBER_FADE)
	{
		gg_map[at] = max(0, was - 1) / 255.0;
		return;
	}
	if (push.kind == GG_TRACK_FADE)
	{
		gg_map[at] = (was + sign(128 - was)) / 255.0;
		return;
	}
	const float2 d = id.xy + 0.5 - push.a;
	const float2 ab = push.b - push.a;
	const float len = max(length(ab), 0.0001);
	const float2 dir = ab / len;
	const float along = dot(d, dir), across = dot(d, float2(dir.y, -dir.x));
	const float rough = gg_hash(world);
	float press = 0, lip = 0;
	if (push.kind == GG_TRACK_SCRAPE || push.kind == GG_TRACK_RUBBER)
	{
		// a tyre that slides: round at both ends, so a bend is one smooth mark, and streaked the way it went
		const float side = length(d - dir * clamp(along, 0, len)) + (rough - 0.5) * 0.7;
		const float half_width = push.half_width;
		const float at_side = across * 0.8 + 512;
		const float streak = lerp(gg_hash(int2(floor(at_side), 7)), gg_hash(int2(floor(at_side) + 1, 7)), frac(at_side));
		const float edge = saturate((half_width - side) * 0.6 + 0.4);
		if (push.kind == GG_TRACK_RUBBER)
		{
			// most at the shoulders, and on the tops of the stones
			const float v = push.deep * edge * lerp(0.68, 1, smoothstep(0.35, 0.85, side / half_width)) * (0.72 + 0.28 * streak) * (0.78 + 0.22 * rough) - push.phase;
			if (v > 0)
				gg_map[at] = max(was, round(255 * saturate(v))) / 255.0;
			return;
		}
		if (side < half_width)
		{
			// scraped out flat, the tread the wheel left there gone
			press = push.deep * (0.5 + 0.35 * streak) * edge;
			if (side < half_width - 1.5)
			{
				gg_map[at] = (128 - 127 * saturate(press)) / 255.0;
				return;
			}
		}
		else
		{
			lip = push.deep * 0.7 * saturate(1 - (side - half_width) / 5) * (0.4 + 0.9 * rough);
		}
	}
	else if (push.kind <= GG_TRACK_PADS)
	{
		// a wheel's or a tank track's way since its last stamp, a little past its ends so a bend leaves no gap
		if (along < -1.5 || along > len + 1.5)
			return;
		const float side = abs(across) + (rough - 0.5);
		const float half_width = push.half_width, x = push.phase + along;
		if (side < half_width)
		{
			const float u = side / half_width;
			float tread;
			if (push.kind == GG_TRACK_TYRE)
				tread = u < 0.14 ? 0.72 : frac((x + side * 0.7) / 6) < 0.5 ? 1 : 0.6; // lugs swept back from a rib
			else
				tread = abs(u - 0.5) < 0.07 ? 0.6 : frac(x / 7) < 0.3 ? 1 : 0.7; // a bar a pad, the pads' joint
			press = push.deep * tread * saturate((half_width - side) * 0.7 + 0.35);
		}
		else
		{
			lip = push.deep * 0.4 * saturate(1 - (side - half_width) / 3) * (0.4 + 0.9 * rough);
		}
	}
	else
	{
		// a boot, a its middle, 12 long at half_width 1: the sole, the heel and the bars across them
		const float f = along / push.half_width;
		const float s = across / push.half_width * (push.kind == GG_TRACK_BOOT_LEFT ? -1 : 1);
		const float2 sole = float2((f - 2.1) / 3.9, (s - 0.25) / 2.25), heel = float2((f + 3.9) / 2.1, s / 1.75);
		const float in_it = max(1 - dot(sole, sole), 1 - dot(heel, heel));
		if (in_it > 0)
			press = push.deep * saturate(in_it * 3) * (frac(f / 2.6) < 0.62 ? 1 : 0.65);
		else if (in_it > -0.7)
			lip = push.deep * 0.25 * (1 + in_it / 0.7) * rough;
		else
			return;
	}
	if (press > 0)
		gg_map[at] = min(was, 128 - 127 * saturate(press)) / 255.0;
	else if (was >= 128 && lip > 0)
		gg_map[at] = max(was, 128 + 127 * saturate(lip)) / 255.0;
}
