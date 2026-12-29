#include "globals.hlsli"
#include "ggPressHF.hlsli"

// GG (#339): one stamp into the map of pressed grass round the camera (ggPressHF.hlsli): a foot, a wheel, a hull or a body lying there,
// from a to b. What stands on it still when it is stamped again lengthens the time the grass takes to come up; so does a second pass

PUSHCONSTANT(push, GGPressPush);

RWTexture2D<uint> gg_map : register(u0);

inline float gg_hash(int2 c, uint salt)
{
	uint h = (uint)c.x * 0x8da6b343u ^ (uint)c.y * 0xd8163841u ^ salt * 0xcb1ab31fu;
	h ^= h >> 13;
	h *= 0x5bd1e995u;
	h ^= h >> 15;
	return (h & 0xFFFFu) / 65536.0;
}

[numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID)
{
	if (any(id.xy >= push.size))
		return;
	const int2 cell = push.start + (int2)id.xy;
	const uint2 at = (uint2)cell & (GG_PRESS_MAP - 1);
	const uint kind = push.kind & 0xFu, tick = (push.kind >> 4u) & 1023u;
	if (kind == GG_PRESS_CLEAR)
	{
		gg_map[at] = 0;
		return;
	}
	const uint was = gg_map[at];
	GGPress old = gg_press_read(was, (float)tick);
	if (kind == GG_PRESS_SWEEP)
	{
		// one that is up again goes before its time comes round once more
		if (was != 0u && old.age >= old.seconds * 1.3)
			gg_map[at] = 0;
		return;
	}

	const float2 p = ((float2)id.xy + 0.5) * GG_PRESS_CELL;
	const float2 ab = push.b - push.a;
	const float len = length(ab);
	const float2 along = len > 0.01 ? ab / len : float2(0, 1);
	const float2 away = p - (push.a + along * clamp(dot(p - push.a, along), 0, len));
	const float side = length(away);
	const float half_width = push.half_width * (0.85 + 0.3 * gg_hash(cell, 7u)); // no ruler's edge
	const float deep = push.deep * saturate((half_width - side) / (GG_PRESS_CELL * 1.5));
	if (deep < 0.05)
		return;

	const float lean = gg_press_lean(old, 1);
	const bool held = was != 0u && old.age <= 1.0;
	float seconds = f16tof32(push.seconds & 0xFFFFu);
	const float grow = f16tof32(push.seconds >> 16u);
	if (held)
		seconds = max(old.seconds + grow, seconds);
	else if (was != 0u)
		seconds = max(seconds, old.seconds - old.age) + max(0, old.seconds - old.age) * 0.5;
	seconds = min(seconds, GG_PRESS_LONGEST);

	// the way it lies: along what went over it, spread a little to both sides; round something set down, out from it. What lies already stays
	float turn = old.turn;
	if (!held && deep >= lean * 0.9)
	{
		const float2 out_ = side > 0.5 ? away / side : along;
		float2 way = out_;
		if (push.kind & GG_PRESS_WAY)
		{
			const float w = ((push.kind >> 14u) & 255u) / 256.0 * 2 * PI;
			way = float2(sin(w), cos(w)) + out_ * (0.7 * saturate(side / max(half_width, 1)));
		}
		turn = atan2(way.x, way.y);
	}
	gg_map[at] = gg_press_pack(tick, seconds, turn, max(deep, lean), gg_hash(cell, tick));
}
