#include "globals.hlsli"
#include "ShaderInterop_Ocean.h"

// GG (#296): the local wave layer, a square of the sea round the camera: each texel's height, its speed, the calm (the sea's
// own waves eased) and the foam, stepped once a frame. A damped wave equation with a weak spring that settles the sea, the
// surface pulled toward each disturbance's depth while it lasts (a rotor's downwash added each frame, a splash held a
// moment), so a dent stands under a press and rings run out from it when it lets go; a sponge at the edges so nothing
// comes back in. When the camera crosses texels the content moves with the square
// (xOceanLocalStep.xy) and what comes in is still water.

Texture2D<float4> input_state : register(t0);
RWTexture2D<float4> output_state : register(u0);

float4 gg_state(int2 q)
{
	const int n = xOceanLocalStep.z;
	if (any(q < 0) || any(q >= n))
		return 0;
	return input_state[q];
}

[numthreads(OCEAN_COMPUTE_TILESIZE, OCEAN_COMPUTE_TILESIZE, 1)]
void main(uint3 DTid : SV_DispatchThreadID)
{
	const int n = xOceanLocalStep.z;
	const int2 p = int2(DTid.xy);
	if (any(p >= n))
		return;
	const float dt = xOceanLocalPhys.w;
	const float texel = xOceanLocalShape.x;

	float4 s = 0;
	float lap = 0;
	if (xOceanLocalIdx.w == 0) // not a fresh start
	{
		const int2 q = p + xOceanLocalStep.xy;
		s = gg_state(q);
		lap = gg_state(q + int2(1, 0)).x + gg_state(q - int2(1, 0)).x + gg_state(q + int2(0, 1)).x + gg_state(q - int2(0, 1)).x - 4 * s.x;
	}

	// the disturbances: each pushes toward its depth, easing to nothing at its radius; the calm and the foam where a strong
	// one presses (full at a depth of 40 units)
	const float2 w = xOceanLocal.xy + (float2(p) + 0.5) * texel;
	float press = 0;
	float weight = 0;
	float cover = 0;
	for (int i = 0; i < xOceanLocalStep.w; ++i)
	{
		const float4 d = xOceanLocalDist[i];
		const float r = max(d.z, texel);
		float f = saturate(1 - length(w - d.xy) / r);
		f = f * f * (3 - 2 * f);
		press += d.w * f;
		weight += f;
		cover = max(cover, f * saturate(d.w / 40.0));
	}

	const float c = xOceanLocalPhys.x / texel;
	const float edge = (float)min(min(p.x, p.y), min(n - 1 - p.x, n - 1 - p.y));
	const float damp = xOceanLocalPhys.y + 6.0 * saturate(1 - edge / 24.0);
	float v = s.y + (c * c * lap - 1.5 * s.x) * dt;
	v *= exp(-damp * dt);
	float h = s.x + v * dt;
	// the pull: toward the disturbances' depth (weighted by their reach here) at xOceanLocalPhys.z a second, the speed eased
	// with it so a held dent doesn't fling the water when it lets go
	[branch]
	if (weight > 0)
	{
		const float a = (1 - exp(-xOceanLocalPhys.z * dt)) * saturate(weight);
		h = lerp(h, -press / weight, a);
		v *= 1 - a;
	}
	float calm = max(s.z * exp(-dt / 1.5), cover);
	float foam = max(s.w * exp(-dt / 2.5), cover * 0.7) + abs(v) * dt * 0.004;
	float4 o = float4(h, v, calm, saturate(foam));
	if (any(isnan(o)) || any(isinf(o)))
		o = 0;
	output_state[p] = o;
}
