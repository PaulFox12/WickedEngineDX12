#ifndef GG_PAVE_WEAR_HF
#define GG_PAVE_WEAR_HF

// GG: worn paving (#306), the spline tool's pavements and Fill Blocks (MaterialComponent::GG_PAVE). A paving texture is a
// tile of a metre or so laid over and over, and its repeat showed as a grid all over the city. Two things break it up:
// - its stones. The game finds how the tile's stones are laid (slabs, running bond or basket weave) from its joints as it
//   makes the material (WickedCall_PaveLayout); each stone laid on the ground then takes the face of another stone of the
//   tile, cut and lying the same way, half of them turned about, so no two metres show the same stones and the joints stay
//   where they are. Each has its own shade and lies a little its own way, a few are newer, stained, cracked across or have
//   lost a corner.
// - its age, by the place in the world and not by the tile: grime and walked pale patches, dirt and moss in the joints, more
//   of it in one part of the town than in the next.
// A tile whose stones aren't found (cobbles) has the second only, its joints by its own occlusion.
// Its relief: the edges in a paving's normal map are a few millimetres wide, gone at eye height, and the paving looked flat, so
// each stone gets a rounded edge of its own a centimetre or two wide. And a normal map is read here with its green down the
// picture (DirectX's way: the meshes' triangles wind clockwise, which turns the tangents' sign), so one with it up (OpenGL's),
// whose stones would stand up at two edges and sink at the other two, is found by the game and turned over.
// userdata.y the layout: its kind (0 none, 1 slabs, 2 running bond, 3 basket weave, 4 the same started the other way),
// stones along the tile's u << 4 and v << 12 (a weave's squares across the tile, and the stones in a square), 1 << 20 where
// its normal map's green is up the picture, and the relief in sixteenths << 24; .z the wear (low half) and the moss (high
// half), 0 to 1, both 0 as its textures; .w the tile's size in units

float gg_pave_hash(int2 c)
{
	uint h = (uint)c.x * 73856093u ^ (uint)c.y * 19349663u;
	h ^= h >> 13;
	h *= 1274126177u;
	h ^= h >> 16;
	return (h & 0xFFFFFF) / 16777216.0;
}
float gg_pave_noise(float2 p)
{
	const float2 i = floor(p);
	const float2 f = p - i;
	const float2 u = f * f * (3 - 2 * f);
	const int2 c = int2(i);
	return lerp(lerp(gg_pave_hash(c), gg_pave_hash(c + int2(1, 0)), u.x), lerp(gg_pave_hash(c + int2(0, 1)), gg_pave_hash(c + int2(1, 1)), u.x), u.y);
}

struct GGPaveStone
{
	bool found;		// its tile's stones are known
	bool turned;	// it shows the other stone turned half round
	bool across;	// its width lies along u
	int2 id;
	float2 at;		// the point from its middle, units, x across it and y along it
	float2 reach;	// its half width and half length, units
};

// the stone at uv, and where in the tile its face is taken from
float2 gg_pave_stone(float2 uv, uint4 userdata, out GGPaveStone stone)
{
	stone = (GGPaveStone)0;
	const uint kind = userdata.y & 0xF;
	if (kind == 0)
		return uv;
	const bool worn = userdata.z != 0;
	const float tile = asfloat(userdata.w);
	const float2 count = float2((userdata.y >> 4) & 0xFF, (userdata.y >> 12) & 0xFF);
	float2 middle, other;	// its middle, and the other stone's, in tiles
	bool across = true;
	float2 half_size;		// in tiles, along u and v
	int2 id;
	if (kind <= 2)
	{
		const float2 size = 1 / count;
		const float row = floor(uv.y * count.y);
		const float shift = kind == 2 && (((int)row) & 1) != 0 ? 0.5 : 0;
		const float column = floor(uv.x * count.x + shift);
		middle = float2(column + 0.5 - shift, row + 0.5) * size;
		half_size = size * 0.5;
		across = half_size.x <= half_size.y;
		// a mesh's tiles start again every 32 (its uvs are half floats)
		id = int2((int)column & ((int)count.x * 32 - 1), (int)row & ((int)count.y * 32 - 1));
		// the counts needn't be powers of two, for which the mask above holds
		id = int2((int)(column - floor(column / (count.x * 32)) * count.x * 32), (int)(row - floor(row / (count.y * 32)) * count.y * 32));
		const float2 pick = floor(float2(gg_pave_hash(id + int2(311, 97)), gg_pave_hash(id + int2(53, 911))) * count);
		const float other_shift = kind == 2 && (((int)pick.y) & 1) != 0 ? 0.5 : 0;
		other = float2(pick.x + 0.5 - other_shift, pick.y + 0.5) * size;
	}
	else
	{
		const float squares = count.x, stones = count.y;
		const float2 cell = floor(uv * squares);
		const float2 f = uv * squares - cell;
		across = ((((int)cell.x + (int)cell.y) & 1) != 0) == (kind == 4);
		const float k = floor((across ? f.x : f.y) * stones);
		const float2 in_cell = across ? float2((k + 0.5) / stones, 0.5) : float2(0.5, (k + 0.5) / stones);
		middle = (cell + in_cell) / squares;
		half_size = (across ? float2(0.5 / stones, 0.5) : float2(0.5, 0.5 / stones)) / squares;
		const float2 round_cell = cell - floor(cell / (squares * 32)) * squares * 32;
		id = int2(round_cell) * (int)stones + (across ? int2(k, 0) : int2(0, k));
		// a square lying the same way: an even number of squares off
		float2 off = floor(float2(gg_pave_hash(id + int2(311, 97)), gg_pave_hash(id + int2(53, 911))) * squares);
		if ((((int)off.x + (int)off.y) & 1) != 0)
			off.y += off.y + 1 < squares ? 1 : -1;
		const float pick = floor(gg_pave_hash(id + int2(7, 613)) * stones);
		other = (cell + off + (across ? float2((pick + 0.5) / stones, 0.5) : float2(0.5, (pick + 0.5) / stones))) / squares;
	}
	stone.found = true;
	stone.id = id;
	stone.across = across;
	stone.turned = worn && gg_pave_hash(id + int2(401, 29)) < 0.5;
	const float2 d = uv - middle;
	stone.at = (across ? d : d.yx) * tile;
	stone.reach = (across ? half_size : half_size.yx) * tile;
	return worn ? other + (stone.turned ? -d : d) : uv;
}

// GG (#237): the paving's depth close by. Its stones are known, so nothing is read for it: the joints lie sunk between them, each
// stone's edge rounded into them, and each stone a little lower or higher than the next. 0 at a stone's top, 1 at a joint's bottom
float gg_pave_sunk(float2 uv, uint4 userdata, out float joint)
{
	userdata.z = 0; // its own face, not another stone's
	GGPaveStone stone;
	gg_pave_stone(uv, userdata, stone);
	const float2 off = stone.reach - abs(stone.at) - 0.07;	// to the joints, less half of one
	const float edge = min(0.45, stone.reach.x * 0.25);
	const float2 fall = saturate(1 - off / edge);
	joint = max(fall.x, fall.y);
	joint *= joint;
	const float own = 0.32 * gg_pave_hash(stone.id + int2(127, 1709));
	return lerp(own, 1, joint);
}
// where the eye's ray meets it: V to the eye, T and B along its u and v; dark how much of the light the joint's walls keep out
float2 gg_pave_parallax(float2 uv, float3 V, float3 T, float3 B, float3 N, float3 sun, float dist, uint4 userdata, out float dark)
{
	dark = 1;
	const float deep = GetFrame().gg_pave_depth * min(1.5, (userdata.y >> 24) / 16.0) * saturate((430 - dist) / 180);
	const float facing = dot(V, N);
	if (deep < 0.02 || facing < 0.06 || (userdata.y & 0xF) == 0)
		return uv;
	const float per_unit = rcp(asfloat(userdata.w));
	const float2 slope = -float2(dot(V, T), dot(V, B)) / max(facing, 0.22) * deep * per_unit;
	const int steps = 10;
	float joint, was = gg_pave_sunk(uv, userdata, joint), at = 0;
	[loop]
	for (int i = 1; i <= steps; ++i)
	{
		const float t = i / (float)steps;
		const float h = gg_pave_sunk(uv + slope * t, userdata, joint);
		if (h <= t)
		{
			const float over = max(0, was - at), under = t - h;
			at = lerp(at, t, over / max(over + under, 0.0001));
			break;
		}
		was = h;
		at = t;
	}
	uv += slope * at;
	const float bottom = gg_pave_sunk(uv, userdata, joint);
	dark = 1 - 0.4 * joint * saturate(deep / 0.5);
	// the stone beside it stands in the sun's way
	const float high = dot(sun, N);
	[branch]
	if (high > 0.06 && bottom > 0.05)
	{
		const float2 to_sun = float2(dot(sun, T), dot(sun, B)) / max(high, 0.15) * deep * per_unit;
		float shade = 0;
		[loop]
		for (int k = 1; k <= 4; ++k)
		{
			const float up = bottom * k / 4.5;
			float unused;
			shade = max(shade, bottom - up - gg_pave_sunk(uv + to_sun * up, userdata, unused));
		}
		dark *= 1 - 0.5 * saturate(shade * 5) * saturate(deep / 0.4);
	}
	return uv;
}

// the paving's age: colour (linear), bump (the normal map's, -1 to 1) and the surface map (occlusion, roughness, metal,
// reflectance) as sampled at the stone's face; up its normal's y, uv as the mesh has it, texel the pixel's size on it, units
void gg_pave_age(GGPaveStone stone, float2 uv, float3 world, float up, float texel, uint4 userdata, inout float3 colour, inout float3 bump, inout float4 surface)
{
	const float set_wear = f16tof32(userdata.z & 0xFFFF);
	const float set_moss = f16tof32(userdata.z >> 16);
	const float tile = asfloat(userdata.w);
	const float relief = (userdata.y >> 24) / 16.0;

	// the map's own bumps, its green put down the picture, and turned with the face it shows
	if (stone.turned)
		bump.xy = -bump.xy;
	if (userdata.y & (1 << 20))
		bump.y = -bump.y;
	bump.xy *= relief;
	// a stone's rounded edge: over the last centimetre and a half it falls away toward the joint
	[branch]
	if (stone.found && relief > 0)
	{
		const float2 off = stone.reach - abs(stone.at);		// to its long edges (x) and its ends (y)
		const float wide_edge = min(0.6, stone.reach.x * 0.35);
		const float2 fall = saturate(1 - off / wide_edge);
		const float2 lean = fall * fall * sign(stone.at) * 0.42 * relief * saturate(2 - texel / wide_edge);
		bump.xy += stone.across ? lean : lean.yx;	// in the tile's u and v
		surface.r *= 1 - 0.35 * saturate(relief) * max(fall.x, fall.y) * max(fall.x, fall.y) * saturate(2 - texel / wide_edge);
	}
	if (userdata.z == 0)
		return;

	// a kerb's face is worn by its height too
	const float2 p = world.xz + (up > 0.5 ? 0 : world.y * 0.7);
	// how old this part of the town is
	const float wear = saturate(set_wear * lerp(0.55, 1.4, smoothstep(0.25, 0.75, gg_pave_noise(p / 2400 + float2(17.3, 5.1)) * 0.65 + gg_pave_noise(p / 980 + float2(3.7, 71.9)) * 0.35)));
	const float moss = saturate(set_moss * lerp(0.35, 1.35, smoothstep(0.3, 0.7, gg_pave_noise(p / 1700 + float2(211.7, 47.3)))));
	const float wide = gg_pave_noise(p / 310 + float2(3.1, 7.7)) * 0.5 + gg_pave_noise(p / 87 + float2(31, 11)) * 0.32 + gg_pave_noise(p / 23 + float2(5, 83)) * 0.18;
	const float close = saturate(1.5 - texel / 2.2);	// the fine noise is over a pixel
	float fine = 0.5;
	[branch]
	if (close > 0)
		fine = lerp(0.5, gg_pave_noise(p / 3.6) * 0.6 + gg_pave_noise(p / 1.1) * 0.4, close);
	float near = 0;			// the stones are over a pixel
	float joint = 1000;		// units to the nearest joint
	[branch]
	if (stone.found)
	{
		near = saturate(1.6 - 0.8 * texel / stone.reach.x);
		joint = max(0, min(stone.reach.x - abs(stone.at.x), stone.reach.y - abs(stone.at.y)));
	}
	else
	{
		near = saturate(1.6 - texel / 3);
		joint = saturate((surface.r - 0.72) / 0.2) * 0.8;
	}
	const float h1 = gg_pave_hash(stone.id + int2(1009, 3)), h2 = gg_pave_hash(stone.id + int2(19, 2003)), h3 = gg_pave_hash(stone.id + int2(701, 509));

	// a strongly coloured paving (red tiles; the streets' grey stone is none): a stone lighter or darker than the next is still
	// a clean one there, so less of that, and its age lies over the colour (below)
	const float high = max(colour.r, max(colour.g, colour.b));
	const float strong = smoothstep(0.42, 0.58, (high - min(colour.r, min(colour.g, colour.b))) / max(high, 0.001)) * saturate(wear * 3);

	// each stone its own shade; a few laid newer, a few stained
	[branch]
	if (stone.found && near > 0)
	{
		float tone = 1 + (h1 - 0.5) * lerp(0.95, 0.6, strong) * wear;
		tone = h2 < 0.03 * wear ? lerp(1.75, 1.25, strong) : h2 > 1 - 0.07 * wear ? 0.5 : tone;
		const float warm = (h3 - 0.5) * 0.3 * wear * near;
		colour *= lerp(1, tone, near) * float3(1 + warm, 1, 1 - warm);
	}

	// grime in patches, and paler where it is walked
	const float grime = smoothstep(0.58 - wear * 0.26, 0.80 - wear * 0.16, wide + (fine - 0.5) * 0.22) * (0.25 + 0.6 * wear) * saturate(wear * 4);
	const float pale = smoothstep(0.56, 0.78, 1 - wide + (fine - 0.5) * 0.16) * wear * 0.45;
	colour *= lerp(1, float3(0.40, 0.33, 0.24), grime);
	colour = colour * (1 - 0.45 * pale) + float3(0.075, 0.071, 0.062) * pale;
	surface.g = saturate(surface.g + grime * 0.1 - pale * 0.06);
	// dust and trodden earth over a strong colour: a film everywhere, thick in patches that cross from stone to stone, more of it
	// on some stones, along their edges and in what is worn out of their faces; old stains; and the colour itself bleached
	[branch]
	if (strong > 0)
	{
		const float mid = gg_pave_noise(p / 41 + float2(57, 23)) * 0.55 + gg_pave_noise(p / 13 + float2(9, 151)) * 0.45;
		const float small = lerp(0.5, gg_pave_noise(p / 5.3 + float2(71, 5)) * 0.4 + gg_pave_noise(p / 1.9 + float2(13, 37)) * 0.35 + gg_pave_noise(p / 0.7) * 0.25, close);
		const float grey = dot(colour, float3(0.2126, 0.7152, 0.0722));
		colour = lerp(colour, grey * float3(1.18, 0.97, 0.82), strong * wear * (0.24 + 0.4 * smoothstep(0.35, 0.7, mid)));
		// scoured by feet and rain: paler scuffs with broken edges
		const float scuff = smoothstep(0.44, 0.68, small * 0.7 + mid * 0.3 + (h2 - 0.5) * 0.12 * near) * strong * saturate(wear * 1.4);
		colour = lerp(colour, colour * 1.18 + float3(0.022, 0.017, 0.012), scuff * 0.7);
		// earth: thick only in patches, ragged along the edges
		const float edge = stone.found ? (1 - smoothstep(0.15, 0.5 + 3.4 * small * small, joint)) * near : 0;
		const float patch = smoothstep(0.46, 0.74, wide * 0.45 + mid * 0.35 + small * 0.2);
		const float dust = saturate(0.10 + 0.22 * h3 * near + 0.55 * patch * (0.45 + 1.1 * small) + 0.6 * edge) * strong * saturate(wear * 1.6);
		colour = lerp(colour, float3(0.112, 0.090, 0.064) * (0.45 + 1.1 * small), dust * 0.85);
		// old stains, and the pits of the face holding dirt
		const float stain = smoothstep(0.52, 0.72, gg_pave_noise(p / 58 + float2(401, 19)) * 0.55 + small * 0.25 + mid * 0.2) * strong * wear;
		const float grain = gg_pave_noise(p / 0.42 + float2(19, 67)) * 0.6 + gg_pave_noise(p / 1.05 + float2(113, 7)) * 0.4;
		const float pit = (1 - smoothstep(0.20, 0.34, grain + (small - 0.5) * 0.5)) * strong * saturate(wear * 1.4) * saturate(1.5 - texel / 0.6);
		colour *= lerp(1, float3(0.45, 0.42, 0.38), saturate(stain * 0.9 + pit * 0.45));
		surface.g = saturate(lerp(surface.g, 0.92, saturate(dust + pit * 0.5)) - scuff * 0.08 - stain * 0.12);
		bump.xy *= 1 - 0.35 * dust;
	}
	// the foot of a kerb's face
	if (up <= 0.5)
		colour *= 1 - 0.45 * saturate(wear * 1.6) * smoothstep(1, 6, uv.y * tile + (fine - 0.5) * 3);

	// dirt in the joints; on worn tiles as wide as their own edges leave it, not a ruled line
	const float open_joint = saturate((0.97 - surface.r) / 0.12);
	joint = max(0, joint + strong * near * ((gg_pave_noise(p / 2.3 + float2(43, 211)) - 0.5) * 1.1 + 0.3));
	colour *= 1 - lerp(0.43, 0.15 + 0.35 * open_joint, strong) * (1 - smoothstep(0.1, 0.42 + 0.4 * fine, joint)) * saturate(wear * 1.6) * near;

	// moss: along the joints in patches, and a film over the stones where it is worst
	float green = 0;
	[branch]
	if (moss > 0)
	{
		const float m = gg_pave_noise(p / 140 + float2(91, 17)) * 0.5 + gg_pave_noise(p / 37 + float2(7, 41)) * 0.3 + gg_pave_noise(p / 8 + float2(7, 41)) * 0.2;
		const float grow = smoothstep(0.68 - moss * 0.42, 0.88 - moss * 0.34, m);
		const float reach = (0.1 + 0.55 * grow * grow) * (0.45 + fine * 1.1);
		green = (1 - smoothstep(reach * 0.45, reach, joint)) * saturate(grow * 1.5) * lerp(0.35, 1, near) * (0.55 + 0.45 * smoothstep(0.3, 0.6, fine));
		// further off the joints are under a pixel: their share of it
		green *= lerp(saturate(2.4 * reach / max(texel, 0.01)), 1, saturate(1.5 - texel / 1.2));
		green = max(green, smoothstep(0.78 - moss * 0.18, 1.0 - moss * 0.18, m + (fine - 0.5) * 0.35) * saturate(moss * 1.4) * 0.44);
		green *= saturate(set_moss * 4) * (up > 0.5 ? 1 : 0.6);
		colour = lerp(colour, lerp(float3(0.030, 0.034, 0.012), float3(0.085, 0.098, 0.032), fine), green * 0.88);
		surface.g = lerp(surface.g, 0.95, green);
	}

	// cracked across, or a corner gone
	float gone = 0;
	[branch]
	if (stone.found && near > 0 && up > 0.5)
	{
		const float e1 = gg_pave_hash(stone.id + int2(83, 1201));
		[branch]
		if (e1 < 0.17 * wear || e1 > 1 - 0.1 * wear)
		{
			const float e2 = gg_pave_hash(stone.id + int2(1511, 37)), e3 = gg_pave_hash(stone.id + int2(607, 151));
			// a stone's size against the 5 x 10 unit one these were drawn on: a larger one's crack bends as much for its length,
			// or it curls back on itself
			const float scale = min(stone.reach.x / 2.46, 4);
			const float2 q = p / max(scale, 1);
			const float bent = ((gg_pave_noise(q / 1.5 + float2(3, 0)) - 0.5) * 0.9 + (gg_pave_noise(q / 0.45) - 0.5) * 0.22) * saturate(2 - texel);
			[branch]
			if (e1 < 0.5)
			{
				float s, c;
				sincos((e2 - 0.5) * 1.9, s, c);
				const float d = abs(stone.at.y * c + stone.at.x * s + ((e3 - 0.5) * 4 + bent) * scale);
				const float width = 0.085 * sqrt(scale);
				const float crack = saturate((width - d) / max(texel, 0.02) + 0.5) * saturate(2 * width / max(texel, 0.02));
				colour *= 1 - 0.86 * crack;
				surface.g = lerp(surface.g, 0.95, crack);
				surface.r *= 1 - 0.5 * crack;
			}
			else
			{
				const float2 corner = stone.reach - stone.at * float2(e2 < 0.5 ? 1 : -1, e3 < 0.5 ? 1 : -1);
				const float size = (1.1 + 2.2 * gg_pave_hash(stone.id + int2(211, 877))) * scale;
				gone = saturate((size - (corner.x + corner.y) + bent * 0.8 * scale) / max(texel, 0.05) + 0.5) * near;
				colour = lerp(colour, float3(0.040, 0.034, 0.025) * (0.5 + fine), gone);
				surface.g = lerp(surface.g, 0.95, gone);
				surface.r *= 1 - 0.35 * gone;
			}
		}
	}

	// each stone settled a little its own way, and its bumps lost under what covers it
	if (stone.found)
		bump.xy += (float2(h2, h3) - 0.5) * 0.26 * wear * near;
	bump.xy *= 1 - 0.8 * max(green, gone);
}

#endif // GG_PAVE_WEAR_HF
