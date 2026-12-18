#include "ggFroxelFogHF.hlsli"

// GG (#263): each froxel column summed front to back. Through a slice of depth d (thousands of units along the ray) with
// density s: what it scatters, dimmed by all the density in front of it, S += T x light x (1 - exp(-s d)) / s; the haze's
// extinction past the fog's own (the haze and the local volumes, the scatter's a) kept apart in a: the fog's own the scene's
// fog already applies, so only the rest dims the scene. The fog's own density is taken again here at the slice's centre
// (the scatter's a holds only the rest). Texel k holds the sums at edge k + 1

Texture3D<float4> input_scatter : register(t0);
RWTexture3D<float4> output : register(u0);

[numthreads(GG_FROXEL_BLOCKSIZE, GG_FROXEL_BLOCKSIZE, 1)]
void main(uint3 DTid : SV_DispatchThreadID)
{
	if (any(DTid.xy >= froxel_grid.xy))
		return;

	const float3 ray = ggFroxelRay(ggFroxelColumnUV(DTid.xy));
	const float rayLength = length(ray);
	const float eyeY = GetCamera().position.y;

	float3 gathered = 0;
	float transmittance = 1;
	float transmittanceMedium = 1;
	float zPrev = 0;
	for (uint k = 0; k < froxel_grid.z; ++k)
	{
		const float z = ggFroxelEdgeZ(k + 1);
		const float d = (z - zPrev) * rayLength * 0.001;
		const float4 v = input_scatter[uint3(DTid.xy, k)];
		const float zMid = ggFroxelEdgeZ(k + 0.5);
		const float sigmaExtra = v.a;
		const float sigma = ggFroxelFogSigma(zMid * rayLength, eyeY + ray.y * zMid) + sigmaExtra;
		const float opticalDepth = sigma * d;
		const float sliceT = exp(-opticalDepth);
		if (opticalDepth > 1e-4)
		{
			gathered += transmittance * v.rgb * (1 - sliceT) / sigma;
		}
		else
		{
			gathered += transmittance * v.rgb * d;
		}
		transmittance *= sliceT;
		transmittanceMedium *= exp(-sigmaExtra * d);
		output[uint3(DTid.xy, k)] = float4(gathered, transmittanceMedium);
		zPrev = z;
	}
}
