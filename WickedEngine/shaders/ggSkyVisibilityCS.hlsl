#include "globals.hlsli"
#include "ShaderInterop_Postprocess.h"

// GG: the share of the sky a point sees past the buildings and hills round it (#284, 2026-12-10, after Ben Houston's fork).
// GameGuru draws the level's static meshes and its terrain from above into a height map once (GGSkyMap.cpp: the highest
// top in each texel of about 2 m, with a chain of max mips so a coarse step can't step over a thin tower). Each half
// resolution pixel marches 16 directions (four a frame, averaged) out over it from 4 m to the reach, keeps each one's highest horizon, and weighs
// the sky left above them by its normal (cosine). The apply pass multiplies the AO by it: the AO darkens a few metres round
// each pixel on screen, this the buildings out to 256 m whether they are on screen or not. The hidden share keeps the part
// of the sky's light the facades bounce back (ggsky_look.y). With the trees' weight above 0 (#291, 2026-12-11) the map has
// a second channel, the same tops with every standing tree's crown over them, marched alongside, and the share seen is
// blended toward the share past the crowns by that weight (leaves let some of the sky through).

#ifndef GG_SKYVIS_APPLY

RWTexture2D<unorm float> output : register(u0);

static const uint GG_SKY_DIRECTIONS = 16;

float gg_sky_height(float2 xz, float level)
{
	const float2 uv = (xz - ggsky_map.xy) * ggsky_map.z;
	return bindless_textures_float[descriptor_index(ggsky_map_index)].SampleLevel(sampler_point_clamp, uv, level) * ggsky_height.y + ggsky_height.x;
}

// with the tree crowns' channel (#291): the tops without the trees and with them, each with its own max mips
float2 gg_sky_heights(float2 xz, float level)
{
	const float2 uv = (xz - ggsky_map.xy) * ggsky_map.z;
	return bindless_textures_float2[descriptor_index(ggsky_map_index)].SampleLevel(sampler_point_clamp, uv, level) * ggsky_height.y + ggsky_height.x;
}

// the sky's light from one direction's half slice between two elevations: the integral of max(0, a sin t + b cos t) cos t
// dt, a the normal's upward part and b its part along the direction (cos t is the slice's share of the solid angle)
float gg_sky_slice(float a, float b, float lo, float hi)
{
	// the normal faces the sky where a sin t + b cos t >= 0: t from -atan2(b, a) to pi - atan2(b, a)
	const float alpha = atan2(b, a);
	lo = max(lo, -alpha);
	hi = min(hi, PI - alpha);
	if (hi <= lo)
		return 0;
	// F(t) = a sin^2 t / 2 + b (t / 2 + sin 2t / 4)
	const float shi = sin(hi);
	const float slo = sin(lo);
	return a * 0.5 * (shi * shi - slo * slo) + b * (0.5 * (hi - lo) + 0.25 * (sin(2 * hi) - sin(2 * lo)));
}

#ifndef GG_SKYVIS_POINT

[numthreads(POSTPROCESS_BLOCKSIZE, POSTPROCESS_BLOCKSIZE, 1)]
void main(uint3 DTid : SV_DispatchThreadID)
{
	if (DTid.x >= ggsky_resolution.x || DTid.y >= ggsky_resolution.y)
		return;
	uint2 dim;
	texture_depth.GetDimensions(dim.x, dim.y);
	const float2 dim_rcp = rcp(dim);
	const uint2 last = dim - 1;
	// the full resolution pixel in this one's middle
	const uint2 p = min(uint2((DTid.xy + 0.5) * ggsky_resolution_rcp * dim), last);
	const bool noweapon = ggsky_noweapon != 0;
	const float z = gg_depth_noweapon(p, noweapon);
	if (z <= 0)
	{
		output[DTid.xy] = 1; // the sky itself
		return;
	}

	// the point and its normal from the depth buffer (as ssgi_deinterleaveCS's gg_depth_normal: each side's step taken from the
	// neighbour nearer in depth, so an edge doesn't bend it)
	const float zr = gg_depth_noweapon(min(p + uint2(1, 0), last), noweapon);
	const float zl = gg_depth_noweapon(uint2(p.x > 0 ? p.x - 1 : 0, p.y), noweapon);
	const float zd = gg_depth_noweapon(min(p + uint2(0, 1), last), noweapon);
	const float zu = gg_depth_noweapon(uint2(p.x, p.y > 0 ? p.y - 1 : 0), noweapon);
	const float2 uv = (float2(p) + 0.5) * dim_rcp;
	const float3 P = reconstruct_position(uv, z);
	const float3 dx = abs(zr - z) < abs(zl - z) ? reconstruct_position(uv + float2(dim_rcp.x, 0), zr) - P : P - reconstruct_position(uv - float2(dim_rcp.x, 0), zl);
	const float3 dy = abs(zd - z) < abs(zu - z) ? reconstruct_position(uv + float2(0, dim_rcp.y), zd) - P : P - reconstruct_position(uv - float2(0, dim_rcp.y), zu);
	float3 N = normalize(cross(dy, dx) + 1e-12);
	if (dot(N, GetCamera().position - P) < 0)
		N = -N;

	// where the march starts: a quarter texel over the point (the map holds each texel's highest top), pushed out of the
	// pixel's own building along its normal's level part, so a facade doesn't take its own roof for its horizon
	const float texel = ggsky_height.z;
	float3 S = P + float3(0, texel * 0.25, 0);
	// eased in from a slope of about 12 degrees to a wall, not switched at one: a ramp near the switch flipped from row to
	// row with the depth's noise and drew stripes (the Long Bien deck's west end, 2026-12-10)
	const float nhl = length(N.xz);
	if (nhl > 0.2)
		S.xz += N.xz / nhl * ggsky_march.w * smoothstep(0.2, 0.7, nhl);

	// under cover (a bridge deck, an arcade) where the map stands over the point on all four corners round it: the sky then
	// comes only from the sides, between the far horizon and the cover's edge. The cover's own height (the lowest of the four)
	// marks where it ends, not the point's: a threshold on the point's height made a band at each step up a wall (2026-12-10).
	// Both answers are made and blended over the cover's last few metres over the point, so the wall shows no seam either
	const float coverLow = min(min(gg_sky_height(S.xz + float2(-texel, -texel), 0), gg_sky_height(S.xz + float2(texel, -texel), 0)),
		min(gg_sky_height(S.xz + float2(-texel, texel), 0), gg_sky_height(S.xz + float2(texel, texel), 0)));
	const float coverEdge = coverLow - ggsky_height.w * 0.5;
	const float covered = saturate((coverLow - S.y - ggsky_height.w) / ggsky_height.w);

	// the tree crowns (#291): the same march over the tops with every standing tree's crown as a disc at its top (the map's
	// second channel), a crown over the point taken as cover as a deck is; the answer blended in by the leaves' weight
	const bool trees = ggsky_trees > 0;
	float coverEdgeT = coverEdge;
	float coveredT = covered;
	if (trees)
	{
		const float coverLowT = min(min(gg_sky_heights(S.xz + float2(-texel, -texel), 0).y, gg_sky_heights(S.xz + float2(texel, -texel), 0).y),
			min(gg_sky_heights(S.xz + float2(-texel, texel), 0).y, gg_sky_heights(S.xz + float2(texel, texel), 0).y));
		coverEdgeT = coverLowT - ggsky_height.w * 0.5;
		coveredT = saturate((coverLowT - S.y - ggsky_height.w) / ggsky_height.w);
	}

	float seenOpen = 0;
	float seenCovered = 0;
	float seenOpenT = 0;
	float seenCoveredT = 0;
	float open = 0;
	// a quarter of the directions a frame (gg_skyvis_spread): four a right angle apart, each pixel of a 2x2 another four and
	// each frame the next, so the blur holds all 16 and so does any pixel's average over four frames
	const uint stride = ggsky_look.z > 0 ? 4 : 1;
	const uint first = ggsky_look.z > 0 ? (((DTid.x & 1) + (DTid.y & 1) * 2 + GetFrame().frame_count) & 3) : 0;
	[loop]
	for (uint i = first; i < GG_SKY_DIRECTIONS; i += stride)
	{
		float2 d;
		sincos((i + 0.5) * (2 * PI / GG_SKY_DIRECTIONS), d.y, d.x);
		float slope = 0; // the highest horizon's rise per unit out, at least level
		float slopePast = 0; // the same past the cover's edge
		bool under = true;
		float edgeRise = 0; // the cover's rise per unit out at its edge (its top taken for its underside)
		float slopeT = 0; // the same three with the crowns
		float slopePastT = 0;
		bool underT = true;
		float edgeRiseT = -1; // below 0: no sample under the crown (one narrower than the first step)
		float r = ggsky_march.x;
		[loop]
		while (r < ggsky_march.y)
		{
			// the coarsest max mip whose texel is no wider than the step to the next sample
			const float level = clamp(log2(max(r * (ggsky_march.z - 1) / texel, 1)), 0, ggsky_map.w - 1);
			float h;
			float hT;
			[branch]
			if (trees)
			{
				const float2 hh = gg_sky_heights(S.xz + d * r, level);
				h = hh.x;
				hT = hh.y;
			}
			else
			{
				h = gg_sky_height(S.xz + d * r, level);
				hT = h;
			}
			const float rise = (h - S.y) / r;
			slope = max(slope, rise);
			if (under && h >= coverEdge)
				edgeRise = rise;
			else
			{
				under = false;
				slopePast = max(slopePast, rise);
			}
			const float riseT = (hT - S.y) / r;
			slopeT = max(slopeT, riseT);
			if (underT && hT >= coverEdgeT)
				edgeRiseT = riseT;
			else
			{
				underT = false;
				slopePastT = max(slopePastT, riseT);
			}
			r *= ggsky_march.z;
		}
		const float a = N.y;
		const float b = dot(N.xz, d);
		open += gg_sky_slice(a, b, 0, PI * 0.5);
		seenOpen += gg_sky_slice(a, b, atan(slope), PI * 0.5);
		if (!under)
			seenCovered += gg_sky_slice(a, b, atan(slopePast), atan(max(edgeRise, slopePast)));
		if (trees)
		{
			seenOpenT += gg_sky_slice(a, b, atan(slopeT), PI * 0.5);
			// a crown narrower than the first step: its edge taken at that step
			const float edgeT = edgeRiseT >= 0 ? edgeRiseT : (coverEdgeT - S.y) / ggsky_march.x;
			if (!underT)
				seenCoveredT += gg_sky_slice(a, b, atan(slopePastT), atan(max(edgeT, slopePastT)));
		}
	}
	// a surface facing down takes little of the sky's light whatever stands round it: its share kept nearer 1 as the part of
	// the sky its normal faces shrinks (a wall faces half of an upward face's, and is taken in full)
	const float faces = saturate(open * stride / (GG_SKY_DIRECTIONS * 0.5) * 3);
	float seen = open > 1e-5 ? saturate(lerp(seenOpen, seenCovered, covered) / open) : 1;
	if (trees)
	{
		// the leaves let part of the sky through: the share seen past the crowns (never more than past the solid tops alone)
		// weighed in by ggsky_trees
		const float seenT = open > 1e-5 ? saturate(lerp(seenOpenT, seenCoveredT, coveredT) / open) : 1;
		seen = lerp(seen, min(seen, seenT), ggsky_trees);
	}
	output[DTid.xy] = lerp(1, seen, faces);
}

#else // GG_SKYVIS_POINT

// GG: the share of the sky seen where the camera stands, for the gun in hand (gg_weapon_skyvis): the weapon is drawn in the
// transparent pass, which reads no AO, so under a bridge deck at night it kept the whole sky's light while the deck went
// dark (the user's run 2671). One thread: the same march from a point ggsky_look.z under the eye (the tree crowns left out),
// the share taken for an upward face and the four level ones and averaged half and half (a gun's faces point every way), with
// the strength and bounce the apply pass gives the AO
static const uint GG_SKY_FACES = 5;

[numthreads(1, 1, 1)]
void main(uint3 DTid : SV_DispatchThreadID)
{
	const float texel = ggsky_height.z;
	const float3 S = GetCamera().position + float3(0, texel * 0.25 - ggsky_look.z, 0);
	const float coverLow = min(min(gg_sky_height(S.xz + float2(-texel, -texel), 0), gg_sky_height(S.xz + float2(texel, -texel), 0)),
		min(gg_sky_height(S.xz + float2(-texel, texel), 0), gg_sky_height(S.xz + float2(texel, texel), 0)));
	const float coverEdge = coverLow - ggsky_height.w * 0.5;
	const float covered = saturate((coverLow - S.y - ggsky_height.w) / ggsky_height.w);

	const float3 normals[GG_SKY_FACES] = { float3(0, 1, 0), float3(1, 0, 0), float3(-1, 0, 0), float3(0, 0, 1), float3(0, 0, -1) };
	float open[GG_SKY_FACES] = { 0, 0, 0, 0, 0 };
	float seenOpen[GG_SKY_FACES] = { 0, 0, 0, 0, 0 };
	float seenCovered[GG_SKY_FACES] = { 0, 0, 0, 0, 0 };
	[loop]
	for (uint i = 0; i < GG_SKY_DIRECTIONS; i++)
	{
		float2 d;
		sincos((i + 0.5) * (2 * PI / GG_SKY_DIRECTIONS), d.y, d.x);
		float slope = 0;
		float slopePast = 0;
		bool under = true;
		float edgeRise = 0;
		float r = ggsky_march.x;
		[loop]
		while (r < ggsky_march.y)
		{
			const float level = clamp(log2(max(r * (ggsky_march.z - 1) / texel, 1)), 0, ggsky_map.w - 1);
			const float h = gg_sky_height(S.xz + d * r, level);
			const float rise = (h - S.y) / r;
			slope = max(slope, rise);
			if (under && h >= coverEdge)
				edgeRise = rise;
			else
			{
				under = false;
				slopePast = max(slopePast, rise);
			}
			r *= ggsky_march.z;
		}
		[unroll]
		for (uint f = 0; f < GG_SKY_FACES; f++)
		{
			const float a = normals[f].y;
			const float b = dot(normals[f].xz, d);
			open[f] += gg_sky_slice(a, b, 0, PI * 0.5);
			seenOpen[f] += gg_sky_slice(a, b, atan(slope), PI * 0.5);
			if (!under)
				seenCovered[f] += gg_sky_slice(a, b, atan(slopePast), atan(max(edgeRise, slopePast)));
		}
	}
	float seen = 0;
	[unroll]
	for (uint f = 0; f < GG_SKY_FACES; f++)
	{
		const float s = open[f] > 1e-5 ? saturate(lerp(seenOpen[f], seenCovered[f], covered) / open[f]) : 1;
		seen += s * (f == 0 ? 0.5 : 0.125);
	}
	output[uint2(0, 0)] = pow(saturate(seen + (1 - seen) * ggsky_look.y), max(ggsky_look.x, 0));
}

#endif // GG_SKYVIS_POINT

#else // GG_SKYVIS_APPLY

RWTexture2D<unorm float> ao : register(u0);

[numthreads(POSTPROCESS_BLOCKSIZE, POSTPROCESS_BLOCKSIZE, 1)]
void main(uint3 DTid : SV_DispatchThreadID)
{
	uint2 dim;
	ao.GetDimensions(dim.x, dim.y);
	if (DTid.x >= dim.x || DTid.y >= dim.y)
		return;
	const float2 uv = (DTid.xy + 0.5) / float2(dim);
	float seen = bindless_textures_float[descriptor_index(ggsky_half_index)].SampleLevel(sampler_linear_clamp, uv, 0);
	[branch]
	if (ggsky_look.w > 0 && GetCamera().texture_lineardepth_index >= 0)
	{
		// the four nearest half resolution texels, each weighted by how near the depth it was made at (its full resolution pixel
		// in the middle) is to this pixel's: a share is never taken across an edge, from the sky or a wall behind
		uint2 hdim;
		bindless_textures_float[descriptor_index(ggsky_half_index)].GetDimensions(hdim.x, hdim.y);
		const float2 hpos = uv * hdim - 0.5;
		const float2 base = floor(hpos);
		const float2 f = hpos - base;
		const float d0 = texture_lineardepth.SampleLevel(sampler_point_clamp, uv, 0);
		float sum = 0, wsum = 0, best = 1, bestd = 1e9;
		[unroll]
		for (uint k = 0; k < 4; ++k)
		{
			const float2 o = float2(k & 1, k >> 1);
			const float2 tuv = (clamp(base + o, 0, float2(hdim) - 1) + 0.5) / float2(hdim);
			const float s = bindless_textures_float[descriptor_index(ggsky_half_index)].SampleLevel(sampler_point_clamp, tuv, 0);
			const float dd = abs(texture_lineardepth.SampleLevel(sampler_point_clamp, tuv, 0) - d0);
			const float bw = (o.x > 0 ? f.x : 1 - f.x) * (o.y > 0 ? f.y : 1 - f.y);
			const float w = bw * saturate(1 - dd / max(d0 * 0.02, 1e-6));
			sum += s * w;
			wsum += w;
			if (dd < bestd) { bestd = dd; best = s; }
		}
		seen = wsum > 1e-4 ? sum / wsum : best;
	}
	// the strength as a power, so above 1 it darkens further without going below black (a lerp past 1 did, 2026-12-10)
	const float kept = pow(saturate(seen + (1 - seen) * ggsky_look.y), max(ggsky_look.x, 0));
	ao[DTid.xy] = ggsky_debug == 1 ? kept : ao[DTid.xy] * kept;
}

#endif // GG_SKYVIS_APPLY
