#ifndef GG_TERRAIN_PAINT_HF
#define GG_TERRAIN_PAINT_HF
// GGMAX: GameGuru's painted terrain textures, for the terrain tile shaders (terrainVirtualTextureUpdateCS.hlsl,
// terrainBakeChunkCS.hlsl). GameGuru's paint map holds a value a cell (0 unpainted, else the painted texture + 1), about
// 77 units a cell on an 8 km map. The per-vertex blendmap (80 units a vertex) drew each painted cell as a soft square,
// a diagonal stroke as a staircase. Here a texel blends the paint map's 4 x 4 cells round it as GameGuru's DX11 page
// shader does (GGTerrainPageGenPS.hlsl, painted edges): each cell's weight bilinear, eased into a cubic B-spline by the
// smoothing, so a stroke's edge follows a smooth line through the cells; a texture's share the sum over its cells, the
// four largest kept; moved by the breakup, for an uneven edge; sharpened by the softness. All faded out on texels a cell
// or more across, which keep the plain bilinear blend. The share of unpainted cells goes to the blendmap's layers (the
// height and slope textures), which GameGuru writes without the paint.
//
// The block GameGuru's settings arrive in follows the blendmap's material table in blendmap_buffer
// (wi::terrain::gg_WritePaintBlock), GG_TERRAIN_PAINT_BLOCK uints:
//	0 flags (bit 0 on), 1 paint map descriptor, 2 paint map resolution, 3 world to paint map scale (uv = world * scale + 0.5),
//	4-5 the tile's world x and z at uv 0.5, 6 the world size of uv 0 to 1, 7 smoothing, 8 softness, 9 breakup,
//	10-41 the material index for paint values 1-32 (0xFFFFFFFF none: the cell counts as unpainted),
//	42 tiling flags (bit 0 on), 43 the rotation mask's descriptor, 44 mask texels per texture repeat, 45 the blendmap layers
//	turned right round (a bit per layer)
//
// Tiling (gg_terrain_sample): GameGuru's DX11 page shader turns each terrain texture sample by a 1024 x 1024 fractal mask
// (values 0-31) laid over the texture's repeats, a little (up to 9 degrees) or right round (32 steps; painted textures and
// the layers flagged to rotate), blending the four cells round the point over the middle 40% of each border, so the
// texture's repeats never line up into a visible grid. Done the same here: the mask and the turns are the level's, not the
// chunk's (each chunk's offset taken in), each cell turned round its own centre so neighbouring chunks agree, and the
// normal map's direction turned back with it.

struct GGTerrainPaint
{
	uint material[4];	// ShaderMaterial index of each painted texture taking part
	float weight[4];
	float auto_share;	// the blendmap layers' share
};

// a value noise, 0 to 1, smooth at a scale of 1 (the paint worn away in a crater's bowl, and gg_EdgeNoise). Its hash is an
// integer one: a float hash of the cell gave neighbouring cells other values for the corner they share once the coordinates
// ran into the thousands (Hanoi's), so the paint's wear broke off in squares with hard edges
float gg_stamp_hash(int2 c)
{
	uint h = (uint)c.x * 73856093u ^ (uint)c.y * 19349663u;
	h ^= h >> 13;
	h *= 1274126177u;
	h ^= h >> 16;
	return (h & 0xFFFFFF) / 16777216.0;
}
float gg_stamp_noise(float2 p)
{
	const float2 i = floor(p);
	const float2 f = p - i;
	const float2 u = f * f * (3 - 2 * f);
	const int2 c = int2(i);
	return lerp(lerp(gg_stamp_hash(c), gg_stamp_hash(c + int2(1, 0)), u.x), lerp(gg_stamp_hash(c + int2(0, 1)), gg_stamp_hash(c + int2(1, 1)), u.x), u.y);
}

// the same from -1 to 1
float gg_EdgeNoise(float2 p)
{
	return gg_stamp_noise(p) * 2 - 1;
}

// a uniform cubic B-spline's four weights at f (0-1, between the second and third of four samples)
float4 gg_BSplineWeights(float f)
{
	float f2 = f * f;
	float f3 = f2 * f;
	float g = 1 - f;
	return float4(g * g * g, 3 * f3 - 6 * f2 + 4, -3 * f3 + 3 * f2 + 3 * f + 1, f3) / 6;
}

// GameGuru's road markings (its spline tool's lines) over a tile texel, as its DX11 page shader drew them: each piece's
// paint from the texel's distance to it (rounded ends, so pieces meet without a seam), anti-aliased over the texel so a
// line holds at any distance, dashed along the line by its phase, worn in patches; the strongest piece's colour. None
// where a texel is wider than a metre (a line there is too thin to show). The block's words 46 and 47: on, the markings
// buffer (wi::terrain::GGPaintBlend::markings). Returns x the paint (0-1), yzw its colour. band: a worn road's surface
// here (a piece whose dash is below 0, #233): the wear (0 none), how far across the road (-1 to 1), how far along it, its
// half width (its lanes each way in the sign bit's place: over 1 lane negative)
float4 gg_terrain_markings(ByteAddressBuffer buf, uint block, float2 uv, float texel_uv, out float4 band)
{
	float4 o = 0;
	band = 0;
	if (buf.Load(block + 46 * 4) == 0)
		return o;
	const float2 origin = asfloat(buf.Load2(block + 16));
	const float size = asfloat(buf.Load(block + 24));
	const float texel = max(size * texel_uv, 0.01);
	if (texel > 400)
		return o;
	ByteAddressBuffer marks = bindless_buffers[descriptor_index(buf.Load(block + 47 * 4))];
	const float cell = asfloat(marks.Load(0));
	const float2 grid_origin = asfloat(marks.Load2(4));
	const uint2 grid_size = marks.Load2(12);
	const uint cells_at = marks.Load(20);
	const uint indices_at = marks.Load(24);
	const uint pieces_at = marks.Load(28);
	const float2 world = origin + (uv - 0.5) * size;
	const int2 c = int2(floor((world - grid_origin) / cell));
	if (any(c < 0) || any(c >= int2(grid_size)))
		return o;
	const uint2 run = marks.Load2(cells_at + (c.y * grid_size.x + c.x) * 8);
	const uint count = min(run.y, 96u);
	for (uint k = 0; k < count; k++)
	{
		const uint at = pieces_at + marks.Load(indices_at + (run.x + k) * 4) * 48;
		const float4 ab = asfloat(marks.Load4(at));
		const float4 line_shape = asfloat(marks.Load4(at + 16)); // half width, dash, gap, phase
		const float4 colour_wear = asfloat(marks.Load4(at + 32));
		const float2 a = ab.xy;
		const float2 piece = ab.zw - a;
		const float len = length(piece);
		const float2 dir = len > 0.001 ? piece / len : float2(1, 0);
		const float2 ap = world - a;
		[branch]
		if (line_shape.y < 0)
		{
			// a band ends square (a little over, more toward its edge, so bands meeting on a bend leave no wedge)
			const float reach = dot(ap, dir);
			const float across = dot(ap, float2(-dir.y, dir.x)) / line_shape.x;
			const float over = 2 + abs(across) * line_shape.x * 0.1;
			if (abs(across) < 1 && reach > -over && reach < len + over && colour_wear.w > band.x)
				band = float4(colour_wear.w, across, line_shape.w + reach, line_shape.z > 1 ? -line_shape.x : line_shape.x);
			continue;
		}
		if (texel > 39.37)
			continue;
		const float along = clamp(dot(ap, dir), 0, len);
		const float dist = length(ap - dir * along);
		float cover = saturate((line_shape.x - dist) / texel + 0.5);
		if (cover <= 0)
			continue;
		if (line_shape.z > 0)
		{
			const float period = line_shape.y + line_shape.z;
			const float pos = fmod(line_shape.w + along, period);
			float in_dash = saturate(min(pos, line_shape.y - pos) / texel + 0.5);
			in_dash = max(in_dash, saturate((pos - period) / texel + 0.5));
			cover *= in_dash;
		}
		if (colour_wear.w > 0)
		{
			const float n = gg_EdgeNoise(world / 40.0) * 0.6 + gg_EdgeNoise(world / 9.0 + 7.3) * 0.4;
			cover *= saturate(1 - colour_wear.w * (1.5 - n));
		}
		if (cover > o.x)
			o = float4(cover, colour_wear.rgb);
	}
	// the craters over the lines (MakeCrater): worn away in patches across each bowl as the stamps are there (gg_terrain_stamps)
	const uint stamps_word = buf.Load(block + 51 * 4);
	[branch]
	if (o.x > 0 && stamps_word != 0)
	{
		ByteAddressBuffer stamps = bindless_buffers[descriptor_index(stamps_word - 1)];
		const uint craters_at = stamps.Load(32);
		const uint craters = min(stamps.Load(40), 256u);
		float wear = 0;
		for (uint q = 0; q < craters; q++)
		{
			const float4 cr = asfloat(stamps.Load4(craters_at + q * 16));
			const float r = length(world - cr.xy) / max(cr.z, 1);
			wear = max(wear, saturate(1 - r * r) * saturate(cr.w / 40));
		}
		if (wear > 0)
		{
			const float n = gg_stamp_noise(world / 36) * 0.65 + gg_stamp_noise(world / 11 + 17.3) * 0.35;
			o.x *= saturate((n - wear * 1.15 + 0.1) / 0.12);
		}
	}
	return o;
}

// how far p is from the nearest border between the cells round points scattered one to a unit square (cracks)
float2 gg_stamp_hash2(int2 c)
{
	return float2(gg_stamp_hash(c), gg_stamp_hash(c + int2(137, 911)));
}
float gg_stamp_border(float2 p)
{
	const int2 n = int2(floor(p));
	const float2 f = p - floor(p);
	int2 nearest = 0;
	float2 to_nearest = 0;
	float best = 8;
	int x, y;
	for (y = -1; y <= 1; y++)
	{
		for (x = -1; x <= 1; x++)
		{
			const float2 r = float2(x, y) + gg_stamp_hash2(n + int2(x, y)) - f;
			const float d = dot(r, r);
			if (d < best)
			{
				best = d;
				to_nearest = r;
				nearest = int2(x, y);
			}
		}
	}
	best = 8;
	for (y = -2; y <= 2; y++)
	{
		for (x = -2; x <= 2; x++)
		{
			const int2 g = nearest + int2(x, y);
			const float2 r = float2(g) + gg_stamp_hash2(n + g) - f;
			const float2 between = r - to_nearest;
			const float d = dot(between, between);
			if (d > 0.00001)
				best = min(best, dot(0.5 * (to_nearest + r), between / sqrt(d)));
		}
	}
	return best;
}

// the nearest of points scattered one to a unit square: its own number (0-1), and how far p is from it
float2 gg_stamp_stone(float2 p)
{
	const int2 n = int2(floor(p));
	const float2 f = p - floor(p);
	float2 best = float2(0, 8);
	for (int y = -1; y <= 1; y++)
	{
		for (int x = -1; x <= 1; x++)
		{
			const int2 c = n + int2(x, y);
			const float2 r = float2(x, y) + gg_stamp_hash2(c) - f;
			const float d = dot(r, r);
			if (d < best.y)
				best = float2(gg_stamp_hash(c + int2(29, 613)), d);
		}
	}
	return float2(best.x, sqrt(best.y));
}

// GG: a worn road's surface (#233), from its band (gg_terrain_markings): the sun and dust fade it in patches of a few
// metres, the wheels keep their tracks darker, cracks run through it and craze where it is worst, tar repairs lie square to
// the road, dust and grit gather along its edges, and past a wear of a half or so the gravel shows through. The ground's
// colour is times keep plus add; its roughness goes to rough by cover and moves by rougher; occlusion times shade
struct GGRoadWear
{
	float3 keep;
	float3 add;
	float cover;	// the share of the surface that is dust, grit or gravel now
	float rougher;
	float shade;
	float smooth_normal;	// the ground's bumps flattened by this (tar)
};
GGRoadWear gg_road_wear(float2 world, float texel, float4 band)
{
	GGRoadWear o;
	o.keep = 1;
	o.add = 0;
	o.cover = 0;
	o.rougher = 0;
	o.shade = 1;
	o.smooth_normal = 0;
	const float half_width = abs(band.w);
	const float side = abs(band.y);
	// all of it eased off over the last 30 cm to the road's edge, where the paint's own soft edge is
	const float wear = band.x * saturate((1 - side) * half_width / 12);
	if (wear <= 0)
		return o;
	const float wide = gg_stamp_noise(world / 230 + 5.7) * 0.6 + gg_stamp_noise(world / 74 + 31.1) * 0.4;
	const float fine = gg_stamp_noise(world / 19 + 11.9) * 0.6 + gg_stamp_noise(world / 5.3 + 2.3) * 0.4;

	// tar repairs: a chance of one in each 9 m or so of each side of the road, more the more worn, their own darker smoother
	// surface with a line of sealant round them
	const float2 lot = float2(band.z / 354, band.y >= 0 ? 0 : 1);
	const int2 lot_cell = int2(floor(lot.x), lot.y + 40);
	float tar = 0, sealant = 0;
	if (gg_stamp_hash(lot_cell) < band.x * 0.55)
	{
		const float2 a = gg_stamp_hash2(lot_cell + int2(53, 7)), b = gg_stamp_hash2(lot_cell + int2(11, 301));
		const float2 centre = float2(lerp(0.3, 0.7, a.x), lerp(0.3, 0.7, a.y));
		const float2 reach = float2(lerp(0.09, 0.26, b.x), lerp(0.13, 0.27, b.y));
		const float2 d = (abs(float2(lot.x - floor(lot.x), side) - centre) - reach) * float2(354, half_width) + (fine - 0.5) * 3;
		const float edge = max(d.x, d.y);
		tar = saturate(0.5 - edge / max(texel, 1));
		sealant = saturate(1.5 - abs(edge) / max(texel, 1.6)) * saturate(3.2 / texel);
	}

	// faded and dusty in patches, the wheels' tracks less so
	const float lanes = band.w < 0 ? 2 : 1;
	const float in_lane = frac(side * lanes);
	const float track = saturate(1 - abs(abs(in_lane - 0.5) - 0.27) / 0.11);
	const float fade = smoothstep(1 - wear * 1.05, 1.42 - wear * 1.05, wide + (fine - 0.5) * 0.16 - track * 0.12) * (1 - tar * 0.85);
	const float bleached = fade * 0.42;
	o.keep = 1 - bleached;
	o.add = float3(0.245, 0.235, 0.215) * (0.82 + fine * 0.36) * bleached;
	o.rougher = fade * 0.1 - track * wear * 0.06;
	o.keep *= 1 - track * wear * 0.12;

	// the repairs, darker than what they patch
	o.keep = lerp(o.keep, o.keep * 0.52, tar);
	o.add *= 1 - tar * 0.4;
	o.keep *= 1 - sealant * 0.45;
	o.add *= 1 - sealant * 0.45;
	o.rougher -= tar * 0.12 + sealant * 0.1;
	o.smooth_normal = tar * 0.45;

	// cracks: long ones 1.5 m or so apart, and a crazed mesh of small ones where it is worst
	[branch]
	if (texel < 10)
	{
		const float2 bent = world + (float2(gg_stamp_noise(world / 13), gg_stamp_noise(world / 13 + 57.1)) - 0.5) * 11;
		const float where = gg_stamp_noise(world / 150 + 83.3) * 0.7 + fine * 0.3;
		const float some = smoothstep(1 - wear * 1.1, 1.25 - wear * 1.1, where);
		float crack = 0;
		[branch]
		if (some > 0)
		{
			const float width = lerp(0.18, 0.62, wear) * (0.45 + fine);
			crack = saturate((width - gg_stamp_border(bent / 61) * 61) / texel + 0.5) * saturate(2 * width / texel) * some;
		}
		const float worst = smoothstep(1.32 - wear * 0.85, 1.5 - wear * 0.85, gg_stamp_noise(world / 105 + 141.7) * 0.8 + wide * 0.2);
		[branch]
		if (worst > 0)
		{
			const float width = 0.3 * (0.4 + fine);
			crack = max(crack, saturate((width - gg_stamp_border(bent / 11.5 + 3.7) * 11.5) / texel + 0.5) * saturate(2 * width / texel) * worst);
		}
		crack *= 1 - tar * 0.9;
		o.keep *= 1 - crack * 0.78;
		o.add *= 1 - crack * 0.78;
		o.rougher += crack * 0.2;
		o.shade = 1 - crack * 0.6;
	}

	// dust and grit along its edges, and the gravel where the surface has gone
	const float grit = smoothstep(0.84, 1.02, side + (wide - 0.5) * 0.14 + (fine - 0.5) * 0.08) * wear * 0.62;
	const float gone_at = 1.06 - saturate((wear - 0.5) * 2) * 0.33;
	const float hole = smoothstep(gone_at, gone_at + 0.045, gg_stamp_noise(world / 47 + 211.3) * 0.86 + fine * 0.2) * (1 - tar);
	// its stones about 3 cm across, each its own shade, dark between them; one even shade where they are finer than the texture
	float stones = 0.9;
	[branch]
	if (hole > 0 && texel < 1.5)
	{
		const float2 stone = gg_stamp_stone(world / 1.3);
		stones = lerp(stones, (0.66 + stone.x * 0.68) * (1.12 - 0.5 * smoothstep(0.3, 0.75, stone.y)), saturate(3 - 2 * texel));
	}
	const float loose = max(grit, hole);
	const float3 gravel = float3(0.215, 0.185, 0.15) * lerp(0.86, stones, hole);
	o.keep *= 1 - loose;
	o.add = o.add * (1 - loose) + gravel * loose;
	o.cover = loose;
	o.shade *= 1 - hole * 0.25;
	return o;
}

#ifdef GG_PAINT_HEIGHTS
// how much a painted texture's share gains where it stands above its own mean height, and loses where it lies below, as a power
// of e (#237's height pictures): the tile shaders' own, below their texture scale. 0 with no height picture
float gg_ground_lift(ByteAddressBuffer buf, uint block, uint materialIndex, float2 uv);
#endif // GG_PAINT_HEIGHTS

// uv: the tile texel's uv in the chunk (0-1); texel_uv: a texel's size in uv
GGTerrainPaint gg_terrain_paint(ByteAddressBuffer buf, uint block, float2 uv, float texel_uv)
{
	GGTerrainPaint o;
	[unroll]
	for (uint z = 0; z < 4; z++)
	{
		o.material[z] = 0;
		o.weight[z] = 0;
	}
	o.auto_share = 1;
	if ((buf.Load(block) & 1u) == 0)
		return o;

	Texture2D<float> paintmap = bindless_textures_float[descriptor_index(buf.Load(block + 4))];
	const int map_res = (int)buf.Load(block + 8);
	const float map_scale = asfloat(buf.Load(block + 12));
	const float2 origin = asfloat(buf.Load2(block + 16));
	const float size = asfloat(buf.Load(block + 24));
	const float edge_smoothing = asfloat(buf.Load(block + 28));
	const float edge_softness = asfloat(buf.Load(block + 32));
	const float edge_breakup = asfloat(buf.Load(block + 36));

	const float2 world = origin + (uv - 0.5) * size;
	float2 uvMat = world * map_scale + 0.5;
	const float2 matCell = uvMat * map_res;
	const float footprint = size * texel_uv * map_scale * map_res; // the texel's size in cells
	const float edgeFade = saturate(2 - footprint * 2);
	const float breakup = edge_breakup * edgeFade;
	const float smoothing = edge_smoothing * edgeFade;
	if (breakup > 0)
	{
		float2 warp = float2(gg_EdgeNoise(matCell * 0.7), gg_EdgeNoise(matCell * 0.7 + 31.7));
		uvMat += warp * (breakup * 0.35 / map_res);
	}

	float2 p = uvMat * map_res - 0.5;
	float2 cellBase = floor(p);
	float2 f = p - cellBase;
	float4 wx = lerp(float4(0, 1 - f.x, f.x, 0), gg_BSplineWeights(f.x), smoothing);
	float4 wy = lerp(float4(0, 1 - f.y, f.y, 0), gg_BSplineWeights(f.y), smoothing);

	// each cell's paint value, 0 where unpainted or off the map: the 4 x 4 cells in four gathers of 2 x 2 (a gather's
	// w, z, x, y are its top left, top right, bottom left, bottom right texels), all in registers (the loops unrolled)
	const int2 base = int2(cellBase) - 1;
	uint cellMat[16];
	float cellWeight[16];
	[unroll]
	for (uint gy = 0; gy < 2; gy++)
	{
		[unroll]
		for (uint gx = 0; gx < 2; gx++)
		{
			const float4 g = paintmap.GatherRed(sampler_point_clamp, (float2(base + int2(gx * 2 + 1, gy * 2 + 1))) / map_res);
			const uint4 v = (uint4)(g * 255 + 0.5);
			const uint i = gy * 8 + gx * 2;
			cellMat[i] = v.w;
			cellMat[i + 1] = v.z;
			cellMat[i + 4] = v.x;
			cellMat[i + 5] = v.y;
		}
	}
	bool alike = true;
	[unroll]
	for (uint cy = 0; cy < 4; cy++)
	{
		[unroll]
		for (uint cx = 0; cx < 4; cx++)
		{
			const int2 cellPos = base + int2(cx, cy);
			if (any(cellPos < 0) || any(cellPos >= map_res) || cellMat[cy * 4 + cx] > 32)
				cellMat[cy * 4 + cx] = 0;
			cellWeight[cy * 4 + cx] = wx[cx] * wy[cy];
			alike = alike && cellMat[cy * 4 + cx] == cellMat[0];
		}
	}
	if (alike)
	{
		const uint mi = cellMat[0] > 0 ? buf.Load(block + (9 + cellMat[0]) * 4) : 0xFFFFFFFF;
		if (mi != 0xFFFFFFFF)
		{
			o.material[0] = mi;
			o.weight[0] = 1;
			o.auto_share = 0;
		}
		return o;
	}

	float share[16];
	[unroll]
	for (uint a = 0; a < 16; a++)
	{
		float s = 0;
		[unroll]
		for (uint b = 0; b < 16; b++) s += cellMat[b] == cellMat[a] ? cellWeight[b] : 0;
		share[a] = s;
	}
	uint blendMat[4];
	float4 pickShare = float4(0, 0, 0, 0);
	[unroll]
	for (uint k = 0; k < 4; k++)
	{
		blendMat[k] = 0;
		[unroll]
		for (uint c = 0; c < 16; c++)
		{
			bool taken = false;
			[unroll]
			for (uint q = 0; q < k; q++) taken = taken || (pickShare[q] > 0 && blendMat[q] == cellMat[c]);
			if (!taken && share[c] > pickShare[k])
			{
				pickShare[k] = share[c];
				blendMat[k] = cellMat[c];
			}
		}
	}

	// moved by the breakup, each texture by a noise of its own, and sharpened by the softness (1 the shares as they are, a
	// blend over a few metres with the smoothing; 0 a crisp line); neither smoothing nor breakup: the plain bilinear blend
	const bool shaped = smoothing > 0 || breakup > 0;
	const float sharpness = shaped ? 1 + 11 * (1 - edge_softness) * edgeFade : 1;
	float4 blendWeight = float4(0, 0, 0, 0);
	[unroll]
	for (uint m = 0; m < 4; m++)
	{
		float pushed = pickShare[m];
		if (pushed > 0 && breakup > 0)
		{
			float2 np = matCell * 1.3 + blendMat[m] * 7.31;
			float n = gg_EdgeNoise(np) * 0.7 + gg_EdgeNoise(np * 2.8 + 11.1) * 0.3;
			pushed = saturate(pushed + n * 0.3 * breakup);
		}
#ifdef GG_PAINT_HEIGHTS
		// GG: where two of them meet, stones and tiles stand proud and what lies lower fills between them
		[branch]
		if (pushed > 0 && blendMat[m] > 0)
		{
			const uint lifted = buf.Load(block + (9 + blendMat[m]) * 4);
			if (lifted != 0xFFFFFFFF)
				pushed *= exp(gg_ground_lift(buf, block, lifted, uv));
		}
#endif // GG_PAINT_HEIGHTS
		blendWeight[m] = pushed > 0 ? pow(pushed, sharpness) : 0;
	}
	float total = dot(blendWeight, float4(1, 1, 1, 1));
	if (total > 0.0001) blendWeight /= total;
	else blendWeight = pickShare / max(dot(pickShare, float4(1, 1, 1, 1)), 0.0001);

	// a texture with almost nothing left isn't sampled
	[unroll]
	for (uint t = 0; t < 4; t++)
	{
		if (blendWeight[t] < 0.002)
			blendWeight[t] = 0;
	}
	blendWeight /= max(dot(blendWeight, float4(1, 1, 1, 1)), 0.0001);

	o.auto_share = 0;
	[unroll]
	for (uint r = 0; r < 4; r++)
	{
		if (blendWeight[r] == 0)
			continue;
		const uint mi = blendMat[r] > 0 ? buf.Load(block + (9 + blendMat[r]) * 4) : 0xFFFFFFFF;
		if (mi == 0xFFFFFFFF) // unpainted, or a value with no texture
		{
			o.auto_share += blendWeight[r];
			continue;
		}
		o.material[r] = mi;
		o.weight[r] = blendWeight[r];
	}
	return o;
}

struct GGTiling
{
	uint on;
	uint maskmap;
	float cells;		// mask texels per texture repeat
	uint rotate_layers;
	float2 origin;
	float size;
};

GGTiling gg_terrain_tiling(ByteAddressBuffer buf, uint block)
{
	GGTiling t;
	t.on = buf.Load(block + 42 * 4) & 1u;
	t.maskmap = buf.Load(block + 43 * 4);
	t.cells = asfloat(buf.Load(block + 44 * 4));
	t.rotate_layers = buf.Load(block + 45 * 4);
	t.origin = asfloat(buf.Load2(block + 16));
	t.size = asfloat(buf.Load(block + 24));
	return t;
}

// a terrain texture at the tile texel uv, ts = (repeats across the chunk, mip) from gg_tile_uv_scale_lod: as stock (uv2 * repeats)
// with the tiling off, else turned by the rotation mask; full: right round; normalmap: rg is a normal's direction (0.5 flat)
half4 gg_terrain_sample(Texture2D tex, GGTiling t, float2 uv, float3 ts, bool full, bool normalmap)
{
	const float2 s = float2(uv.x, 1 - uv.y) * ts.xy;
	[branch]
	if (t.on == 0 || t.cells <= 0 || t.size <= 0)
		return tex.SampleLevel(sampler_linear_wrap, s, ts.z);

	// the chunk's offset in the level's texture coordinates (u along x, v against z): s plus it is the level's coordinate;
	// its whole part is left out of the sampling (the texture wraps) and out of the mask (it wraps at 1024)
	const float2 n = float2(t.origin.x / t.size - 0.5, -t.origin.y / t.size - 0.5) * ts.xy;
	const float2 ul = s + frac(n);
	const float2 nk = n * t.cells;
	const float2 mT = nk - 1024 * floor(nk / 1024) + s * t.cells - 0.5; // mask texel coordinate, a cell's centre at its whole number
	const float2 c0 = floor(mT);
	const float2 f = smoothstep(0.3, 0.7, mT - c0);
	Texture2D<float> mask = bindless_textures_float[descriptor_index(t.maskmap)];

	half4 acc = 0;
	[unroll]
	for (uint q = 0; q < 4; q++)
	{
		const float2 d = float2(q & 1, q >> 1);
		const float w = (d.x > 0 ? f.x : 1 - f.x) * (d.y > 0 ? f.y : 1 - f.y);
		[branch]
		if (w <= 0)
			continue;
		const float m = floor(mask.Load(int3(int2(c0 + d) & 1023, 0)) * 255 + 0.5);
		const float a = full ? m * 0.19634954 : (m - 16) * 0.0098174770; // DX11's terrain_maskRotMat
		float sn, cs;
		sincos(a, sn, cs);
		const float2 rel = (mT - c0 - d) / t.cells; // from the cell's centre, in texture repeats
		const float2 r = ul - rel + float2(cs * rel.x - sn * rel.y, sn * rel.x + cs * rel.y);
		half4 v = tex.SampleLevel(sampler_linear_wrap, r, ts.z);
		[branch]
		if (normalmap)
		{
			const float2 nn = v.rg * 2 - 1;
			v.rg = half2(float2(nn.x * cs + nn.y * sn, -nn.x * sn + nn.y * cs) * 0.5 + 0.5);
		}
		acc += (half)w * v;
	}
	return acc;
}

// GG: terrain stamps (#241): decals baked into the tile texture, as the road lines are. Block word 51 is the stamps
// buffer's descriptor plus one (0 none); its layout (GameGuru's GGTerrainWicked_BuildStamps): words 0 the cell size, 1-2
// the grid's origin, 3-4 its size, 5 where the cells' runs are, 6 the indices, 7 the stamps, 8 the craters, 9 the craters'
// indices; a cell's run is its first index and count; a stamp is 16 words: the centre x z and its x axis (a unit vector on
// the ground), its half width and depth, opacity, alpha cut (0 blended), the texture's descriptor, flags, roughness, its
// craters' first index, a tint, its craters' count; a crater is x, z, radius, depth. Returns the colour premultiplied by the
// cover (xyz) and the cover (w), the stamps laid in their order; rough the cover's roughness

float4 gg_terrain_stamps(ByteAddressBuffer buf, uint block, float2 uv, float texel_uv, out float rough)
{
	float4 o = 0;
	rough = 0;
	const uint word = buf.Load(block + 51 * 4);
	if (word == 0)
		return o;
	const float2 origin = asfloat(buf.Load2(block + 16));
	const float size = asfloat(buf.Load(block + 24));
	const float texel = max(size * texel_uv, 0.01);
	ByteAddressBuffer stamps = bindless_buffers[descriptor_index(word - 1)];
	const float cell = asfloat(stamps.Load(0));
	const float2 grid_origin = asfloat(stamps.Load2(4));
	const uint2 grid_size = stamps.Load2(12);
	const uint cells_at = stamps.Load(20);
	const uint indices_at = stamps.Load(24);
	const uint stamps_at = stamps.Load(28);
	const float2 world = origin + (uv - 0.5) * size;
	const int2 c = int2(floor((world - grid_origin) / cell));
	if (any(c < 0) || any(c >= int2(grid_size)))
		return o;
	const uint2 run = stamps.Load2(cells_at + (c.y * grid_size.x + c.x) * 8);
	const uint count = min(run.y, 64u);
	for (uint k = 0; k < count; k++)
	{
		const uint at = stamps_at + stamps.Load(indices_at + (run.x + k) * 4) * 64;
		const float4 place = asfloat(stamps.Load4(at));		// centre x z, axis cos sin
		const float4 shape = asfloat(stamps.Load4(at + 16));	// half width, half depth, opacity, alpha cut
		const uint4 look = stamps.Load4(at + 32);				// texture, flags and wear, roughness, craters' first
		const float3 tint = asfloat(stamps.Load3(at + 48));
		const float2 d = world - place.xy;
		const float lx = dot(d, place.zw);
		const float lz = dot(d, float2(-place.w, place.z));
		if (abs(lx) > shape.x || abs(lz) > shape.y)
			continue;
		Texture2D tex = bindless_textures[descriptor_index(look.x)];
		float tw, th;
		tex.GetDimensions(tw, th);
		// v runs against the stamp's second axis, or with it where flag bit 0 says the decal's v side points the other way
		const float2 tuv = float2(lx / (2 * shape.x) + 0.5, (look.y & 1) ? (0.5 + lz / (2 * shape.y)) : (0.5 - lz / (2 * shape.y)));
		const float lod = max(0, log2(max(texel * tw / (2 * shape.x), texel * th / (2 * shape.y))));
		const float4 s = tex.SampleLevel(sampler_linear_clamp, tuv, lod);
		float a = shape.w > 0 ? saturate((s.a - shape.w) / 0.1 + 0.5) : s.a;
		a *= shape.z;
		// the craters over it: the paint worn away in patches across each bowl, more the deeper into it (none at the rim, nearly
		// all at the middle of a crater 40 units deep or more), so the markings dip with the ground but don't lie fresh at the
		// bottom of a hole
		const uint craters = stamps.Load(at + 60);
		if (a > 0 && craters > 0)
		{
			const uint craters_at = stamps.Load(32);
			const uint crater_indices_at = stamps.Load(36);
			float wear = 0;
			for (uint q = 0; q < min(craters, 16u); q++)
			{
				const float4 cr = asfloat(stamps.Load4(craters_at + stamps.Load(crater_indices_at + (look.w + q) * 4) * 16));
				const float r = length(world - cr.xy) / max(cr.z, 1);
				wear = max(wear, saturate(1 - r * r) * saturate(cr.w / 40));
			}
			if (wear > 0)
			{
				const float n = gg_stamp_noise(world / 36) * 0.65 + gg_stamp_noise(world / 11 + 17.3) * 0.35;
				a *= saturate((n - wear * 1.15 + 0.1) / 0.12);
			}
		}
		// the road lines' wear (#241, flags' high 8 bits): the same patches as gg_terrain_markings' here, so a zebra fades where
		// the lines beside it do
		const float paint_wear = ((look.y >> 16) & 255) / 255.0;
		if (a > 0 && paint_wear > 0)
		{
			const float n = gg_EdgeNoise(world / 40.0) * 0.6 + gg_EdgeNoise(world / 9.0 + 7.3) * 0.4;
			a *= saturate(1 - paint_wear * (1.5 - n));
		}
		if (a <= 0)
			continue;
		o.rgb = o.rgb * (1 - a) + s.rgb * tint * a;
		o.w = o.w * (1 - a) + a;
		rough = rough * (1 - a) + asfloat(look.z) * a;
	}
	return o;
}

#endif // GG_TERRAIN_PAINT_HF
