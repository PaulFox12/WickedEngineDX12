#ifndef GG_PRESS_HF
#define GG_PRESS_HF

// GG (#339): the grass pressed down round the camera (ggPressCS writes it, hairparticle_simulateCS lays the blades by it): a cell of
// GG_PRESS_CELL units a texel, wrapping. A texel holds when it was last pressed (half seconds, 1024 of them round), how long the grass
// takes to be up again, the way it lies and how flat, 0 never pressed: so nothing has to fade it
#define GG_PRESS_LONGEST 300.0

struct GGPress
{
	float age;		// seconds since something stood on it
	float seconds;	// until it is up again
	float turn;		// the way it lies, from +z toward +x
	float deep;		// 0 to 1 flat
};

inline uint gg_press_pack(uint tick, float seconds, float turn, float deep, float dither)
{
	const uint s = (uint)clamp(floor(seconds / 3 + dither), 1, 127);
	const uint d = (uint)clamp(round(deep * 127), 1, 127);
	const uint w = (uint)(int)round(turn / (2 * PI) * 256) & 255u;
	return (tick & 1023u) | (s << 10u) | (w << 17u) | (d << 25u);
}

// now in half seconds, whole or not
inline GGPress gg_press_read(uint v, float now)
{
	GGPress p;
	float age = now - (float)(v & 1023u);
	if (age < -1)
		age += 1024; // the clock came round; just under 0 is a stamp made this frame
	p.age = max(age, 0) * 0.5;
	p.seconds = ((v >> 10u) & 127u) * 3.0;
	p.turn = ((v >> 17u) & 255u) / 256.0 * 2 * PI;
	p.deep = (v >> 25u) / 127.0;
	return p;
}

// how flat it still lies: a little up once it is let go, then slowly and faster toward the end; pace a blade's own, about 1. What stands on it
// stamps it again every quarter of a second or so, a stamp's time is good to half a second: until one is a second old it holds, or it would pulse
inline float gg_press_lean(GGPress p, float pace)
{
	if (p.seconds <= 0)
		return 0;
	const float t = saturate(p.age / (p.seconds * pace));
	return p.deep * (0.82 + 0.18 * exp(-max(p.age - 1, 0) / 2)) * (1 - t * t * (3 - 2 * t));
}

#endif // GG_PRESS_HF
