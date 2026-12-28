#include "globals.hlsli"
#include "ShaderInterop_Postprocess.h"

// GG (#314): what the focus blur (Lua SetFocusBlur) is focused on: the distance of what stands at the middle of the picture, or
// the one given, eased from one to the next as an eye does, in the inverse of the distance. One value kept from frame to frame
// params0: the distance given (0 finds it), nearer than this is the gun in hand and never looked at, the share taken this
// frame, 1 on the first frame (taken whole)

PUSHCONSTANT(postprocess, PostProcess);

Texture2D<float> input_lineardepth : register(t0); // without the first person gun where that is known

RWBuffer<float> focus : register(u0);

[numthreads(1, 1, 1)]
void main()
{
	const float old = focus[0];
	const float near_sharp = postprocess.params0.y;
	float found = 0;
	if (postprocess.params0.x > 0)
	{
		found = 1 / postprocess.params0.x;
	}
	else
	{
		uint2 dim;
		input_lineardepth.GetDimensions(dim.x, dim.y);
		const float z_far = GetCamera().z_far;
		float near_first[25]; // each point's inverse distance, the nearest first
		uint count = 0;
		for (int y = -2; y <= 2; ++y)
		{
			for (int x = -2; x <= 2; ++x)
			{
				const float z = input_lineardepth[uint2(dim * 0.5 + float2(x, y) * dim.y * 0.006)] * z_far;
				if (z < near_sharp)
					continue;
				const float v = 1 / z;
				uint at = count++;
				while (at > 0 && near_first[at - 1] < v)
				{
					near_first[at] = near_first[at - 1];
					at--;
				}
				near_first[at] = v;
			}
		}
		// a third of the way from the nearest: a body that fills a part of the middle is looked at, a stalk of grass across it isn't
		if (count > 0)
			found = near_first[count / 3];
	}
	const bool first = postprocess.params0.w > 0 || !(old > 0);
	focus[0] = found > 0 ? (first ? found : lerp(old, found, postprocess.params0.z)) : (first ? 1 / 2000.0 : old);
}
