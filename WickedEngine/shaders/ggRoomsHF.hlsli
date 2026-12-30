#ifndef WI_GG_ROOMS_HF
#define WI_GG_ROOMS_HF

// GG: rooms behind the windows (#310; MaterialComponent::GG_ROOMS). A room is a box in the building's own space, kept with its mesh
// (GeometrySubresource gg_vb_rooms, made by GGWindowRooms.h from what the building's DBO holds), three float4 each:
//   its front left floor corner as seen from its street x, y, z; its picture's row + 1 (0 by the pane's kind)
//   the way along its front wall to the right x, z; how wide; how deep (0 the picture's own depth)
//   how high; how far its left and its right wall lean over a unit of depth (0 square to the front); its number, 0 to 15, + 16 for
//   each time more than once its picture repeats along its width: a cafe or a hall wider than a picture is one room, every other
//   repeat the other way round so they join, a lamp in each and no wall between; + 256 for each unit from its walls to a core in
//   its middle, 0 none (an open floor's lifts and stairs: a block to the ceiling, its walls the picture's back wall)
// Its picture repeats along its depth too, as often as its own depth goes into the room's
// A pane's second coordinates only name its room, (number of the box + 0.5) / 4096, box 0 none: where the eye's ray meets the pane says
// the rest, so a room is the same one from every window that looks into it, whichever way that window faces, and the wall between two
// rooms one wall from both. The ray is followed in to the wall, floor or ceiling it meets, and that is looked up in FrameCB
// gg_rooms_index's picture: a room a row, its left wall, right wall, ceiling, floor, back wall and front wall (from the inside) across,
// the front wall's alpha the room's depth / 2048 (1 the engine's own). The pane's kind is its row of the 16 in the windows' own
// pictures, and counts only while the room names no picture itself. The windows' own colour picture's alpha is how bare the glass is:
// 0 a painted frame or curtain, which stays. Nothing here is geometry: it costs a pixel of a lit window three texture reads.
// A room with windows on more than one wall shows the others from inside (#334): room 0's first float, over 0, says where the table's
// lists start, four floats a room for its left, right, back and front wall (first * 32 + how many), each window two corners on its wall

struct GGRoom
{
	half3 colour;	// what is seen in the room, its walls' own colour
	half light;		// how much of its lamp reaches there, 1 on the room's average
	half day;		// how much of the window's daylight reaches there
	half blend;		// 0 the pane as it was: no room, a blind or a curtain, or too far off to see into
	half glass;		// 1 where the ray goes out again by another window of the room
	half3 outside;	// and what it sees there
};

// the picture for a window's kind; under 0 the pane stays as it is
int gg_room_picture(in uint kind, in uint chance)
{
	switch (kind)
	{
	case 0: return chance & 1;			// an office
	case 1: return chance & 1;
	case 2: return 1;					// one worked in late: nearly empty
	case 4: return 2 + (chance & 3);	// a bulb, a tube, a television: a flat's rooms
	case 5: return 2 + (chance & 3);
	case 7: return 2 + (chance & 1);
	case 8: return 7;					// a lobby, a hall
	case 9: return 6;					// a shop
	case 11: return 7;
	case 12: return chance % 6;			// no light on
	case 13: return chance % 6;
	case 14: return chance % 6;
	case 15: return chance % 6;
	default: return -1;					// a blind, a curtain, the stairs
	}
}

// solid things in a room (#326; FrameCB gg_furniture_index, made by WickedCall_LoadRoomFurniture from interior_furniture.txt): one float4
// (how many pictures, the things' own picture's descriptor or -1), one a picture (its first, how many, the row + 1 of the same room
// painted bare, for where they are drawn, 0 none), then four a thing:
//   where its middle is: a share of the room's width + cm, a share of its depth + cm (0 at the left wall, at the window)
//   how far off the floor, how wide, how high, how deep, cm
//   its colour; which way its front looks (0 the window, 1 right, 2 the back, 3 left), + 4 a flat card turned to the eye
//   its piece of the picture (none where the third isn't over the first): its top, its front and its side across
// at, dir the eye's ray in the room, one the width of the room or of one of its repeats, cm a centimetre in the building's space, lists
// the room's other windows (nothing tall stands before one), hit how far to the wall it met there, met that place
struct GGThing
{
	half3 colour;
	float t;	// how far along the ray, under 0 nothing met
	float3 p;	// where, 0 to 1 in its own repeat, that one's way round
	float3 n;
	half shade;	// what stands by the wall or floor met keeps from it
};
GGThing gg_room_thing(in int picture, in float3 at, in float3 dir, in float3 size, in float one, in uint repeats, in bool flip, in float cm, in float4 lists, in float hit, in float3 met, in float texel)
{
	GGThing r = (GGThing)0;
	r.t = -1;
	r.shade = 1;
	Buffer<float4> things = bindless_buffers_float4[descriptor_index(GetFrame().gg_furniture_index)];
	const float4 head = things[0];
	if (picture >= (int)head.x)
		return r;
	const float2 list = things[1 + picture].xy;
	if (list.y < 1)
		return r;
	if (flip)
	{
		at.x = size.x - at.x;
		met.x = size.x - met.x;
		dir.x = -dir.x;
	}
	int cell = clamp((int)floor(at.x / one), 0, (int)repeats - 1);
	const int last = clamp((int)floor(met.x / one), 0, (int)repeats - 1);
	const int way = last > cell ? 1 : -1;
	const float2 flat_dir = normalize(dir.xz + 1e-6);
	float best = hit;
	int found = -1;
	float3 found_at = 0, found_dir = 0;
	for (uint c = 0; c < 4; c++)
	{
		float3 o = at, d = dir, m = met;
		o.x -= cell * one;
		m.x -= cell * one;
		const bool turned = (cell & 1) != 0;
		if (turned)
		{
			o.x = one - o.x;
			m.x = one - m.x;
			d.x = -d.x;
		}
		const float3 inv = rcp(select(abs(d) < 1e-6, 1e-6, d));
		for (uint k = 0; k < min((uint)list.y, 24u); k++)
		{
			const uint i = (uint)list.x + k * 4;
			const float4 place = things[i], big = things[i + 1] * cm, look = things[i + 2];
			const uint kind = (uint)look.w;
			// nothing over a metre high before another window
			if (big.x + big.z > 100 * cm)
			{
				const bool other = turned != flip;
				const float w = place.x <= 0 ? (other ? lists.y : lists.x) : place.x >= 1 ? (other ? lists.x : lists.y) : place.z >= 1 ? lists.z : place.z <= 0 ? lists.w : 0;
				if (((uint)w & 31) > 0)
					continue;
			}
			const float3 mid = float3(place.x * one + place.y * cm, big.x + big.z * 0.5, place.z * size.z + place.w * cm);
			const float3 h = float3((kind & 1) ? big.w : big.y, big.z, (kind & 1) ? big.y : big.w) * 0.5;
			// what stands near keeps the light from the floor and the walls
			const float3 off = max(0, abs(m - mid) - h);
			r.shade = min(r.shade, (half)lerp(0.5, 1, saturate(length(off) / (30 * cm))));
			float t;
			if (kind < 4)
			{
				const float3 t0 = (mid - h - o) * inv, t1 = (mid + h - o) * inv;
				const float3 lo = min(t0, t1), hi = max(t0, t1);
				t = max(lo.x, max(lo.y, lo.z));
				if (t >= min(hi.x, min(hi.y, hi.z)) || t <= 0 || t >= best)
					continue;
			}
			else
			{
				float2 fd = flat_dir;
				if (turned)
					fd.x = -fd.x;
				t = dot(mid.xz - o.xz, fd) / max(1e-4, dot(d.xz, fd));
				const float3 q = o + d * t - mid;
				const float2 on = float2(dot(q.xz, float2(fd.y, -fd.x)) / big.y + 0.5, 0.5 - q.y / big.z);
				const float4 piece = things[i + 3];
				if (t <= 0 || t >= best || any(on < 0) || any(on > 1) || head.y < 0 || piece.z <= piece.x)
					continue;
				if (bindless_textures[descriptor_index((int)head.y)].SampleLevel(sampler_linear_clamp, lerp(piece.xy, piece.zw, on), 0).a < 0.5)
					continue;
			}
			best = t;
			found = (int)i;
			found_at = o;
			found_dir = d;
		}
		if (cell == last || found >= 0)
			break;
		cell += way;
	}
	if (found < 0)
		return r;

	const float4 place = things[found], big = things[found + 1] * cm, look = things[found + 2], piece = things[found + 3];
	const uint kind = (uint)look.w;
	const float3 mid = float3(place.x * one + place.y * cm, big.x + big.z * 0.5, place.z * size.z + place.w * cm);
	const float3 h = float3((kind & 1) ? big.w : big.y, big.z, (kind & 1) ? big.y : big.w) * 0.5;
	const float3 q = found_at + found_dir * best;
	const float3 rel = q - mid;
	r.t = best;
	r.p = saturate(q / float3(one, size.yz));
	r.colour = (half3)look.rgb;
	float2 on;
	float third = 0;
	if (kind < 4)
	{
		const float2 front = kind == 0 ? float2(0, -1) : kind == 1 ? float2(1, 0) : kind == 2 ? float2(0, 1) : float2(-1, 0);
		const float across = dot(rel.xz, float2(-front.y, front.x)) / big.y, out_by = dot(rel.xz, front) / big.w;
		const float3 e = abs(rel) / h;
		if (e.y >= e.x && e.y >= e.z)	{ r.n = float3(0, sign(rel.y), 0); on = float2(across + 0.5, out_by + 0.5); }
		else if (e.x >= e.z)			{ r.n = float3(sign(rel.x), 0, 0); third = 2; }
		else							{ r.n = float3(0, 0, sign(rel.z)); third = 2; }
		if (third > 0)
		{
			const bool is_front = dot(r.n.xz, front) > 0.5;
			third = is_front ? 1 : 2;
			on = float2(abs(dot(r.n.xz, front)) > 0.5 ? across + 0.5 : out_by + 0.5, 0.5 - rel.y / big.z);
		}
	}
	else
	{
		r.n = float3(0, 0.6, -0.8);
		on = float2(dot(rel.xz, float2(found_dir.z, -found_dir.x) / max(1e-4, length(found_dir.xz))) / big.y + 0.5, 0.5 - rel.y / big.z);
	}
	[branch]
	if (head.y >= 0 && piece.z > piece.x)
	{
		Texture2D tex = bindless_textures[descriptor_index((int)head.y)];
		float2 dim;
		tex.GetDimensions(dim.x, dim.y);
		const float2 lo = kind < 4 ? float2(piece.x + (piece.z - piece.x) * third / 3, piece.y) : piece.xy;
		const float2 hi = kind < 4 ? float2(piece.x + (piece.z - piece.x) * (third + 1) / 3, piece.w) : piece.zw;
		const float lod = clamp(log2(max(1e-4, texel * (hi.x - lo.x) * dim.x / max(1, big.y))), 0, 4);
		const float2 inset = min(0.5 * exp2(ceil(lod)) / dim, (hi - lo) * 0.5);
		r.colour = tex.SampleLevel(sampler_linear_clamp, clamp(lerp(lo, hi, saturate(on)), lo + inset, hi - inset), lod).rgb;
	}
	else if (r.n.y < 0.5)
	{
		// a plain one: a little darker toward its foot
		r.colour *= (half)(0.8 + 0.2 * saturate(rel.y / big.z + 0.5));
	}
	return r;
}

// table the mesh's rooms, room the pane's second coordinates, P where the pane is seen, away the eye's distance to the pane's plane,
// N out of the wall, dir_world the eye's own ray (from the view's corners: the world's floats are too coarse for its slope across a
// pixel), world the building's place, kind_uv the window's place in the windows' picture
GGRoom gg_room(in int table, in float room, in float3 P, in float away, in float3 N, in float3 dir_world, in float4x4 world, in float2 kind_uv, in float bias)
{
	GGRoom r = (GGRoom)0;
	const float facing = -dot(dir_world, N);
	const float3 pane = dir_world / max(0.0001, facing);	// where the ray meets the pane, for a plane 1 away
	const float3 step_x = ddx_coarse(pane) * away, step_y = ddy_coarse(pane) * away;
	const uint id = (uint)max(0, room * 4096.0);
	if (table < 0 || id == 0 || facing < 0.02 || abs(N.y) > 0.5)
		return r;
	Buffer<float4> gg_table = bindless_buffers_float4[descriptor_index(table)];
	const float4 a = gg_table[id * 3], b = gg_table[id * 3 + 1], c = gg_table[id * 3 + 2];

	const float3 origin = world._m03_m13_m23;
	const uint kind = (uint)clamp(frac(kind_uv.y) * 16, 0, 15);
	const uint chance = ((uint)c.w * 7u + (uint)abs(round(origin.x * 0.25)) * 3u + (uint)abs(round(origin.z * 0.25)) * 5u) & 15u;
	Texture2D gg_rooms = bindless_textures[descriptor_index(GetFrame().gg_rooms_index)];
	float2 gg_dim;
	gg_rooms.GetDimensions(gg_dim.x, gg_dim.y);
	const float gg_rows = max(1, floor(gg_dim.y * 6 / gg_dim.x + 0.5));
	int picture = gg_room_picture(kind, chance);
	if (a.w > 0)
		picture = min((uint)a.w - 1, (uint)gg_rows - 1);
	if (picture < 0)
		return r;

	// into the building's own space, and there into the room's: x along its front wall, y up, z in
	const float3x3 turn = (float3x3)world;
	const float3 scale2 = max(1e-8, float3(dot(turn._m00_m10_m20, turn._m00_m10_m20), dot(turn._m01_m11_m21, turn._m01_m11_m21), dot(turn._m02_m12_m22, turn._m02_m12_m22)));
	const float3 here = mul(P - origin, turn) / scale2 - a.xyz, ray = mul(dir_world, turn) / scale2, out_of = mul(N, turn) / scale2;
	const float2 along = b.xy, in_to = float2(-b.y, b.x);
	const float3 at = float3(dot(here.xz, along), here.y, dot(here.xz, in_to));
	const float3 dir = float3(dot(ray.xz, along), ray.y, dot(ray.xz, in_to));
	const float gg_own = gg_rooms.SampleLevel(sampler_point_clamp, float2(5.5 / 6, (picture + 0.5) / gg_rows), 0).a;
	const float own_deep = gg_own < 0.995 ? max(40, gg_own * 2048) : picture == 7 ? 280 : picture == 6 ? 220 : 160 + 12 * (chance & 3);
	const float deep = b.w > 0 ? b.w : own_deep;
	const float3 size = float3(max(1, b.z), max(1, c.x), deep);
	const float texel = sqrt(max(dot(step_x, step_x), dot(step_y, step_y)));	// units a pixel
	r.blend = saturate((size.y * sqrt(scale2.y) / max(texel, 0.0001) - 10) / 20);	// a storey under 10 pixels high as before, from 30 all of it
	if (r.blend <= 0)
		return r;

	// how far to each side of the room, along the ray: the side walls may lean
	const float left_in = dir.x - c.y * dir.z, right_in = dir.x - c.z * dir.z;
	const float t_left = left_in < -1e-5 ? max(0, at.x - c.y * at.z) / -left_in : 1e9;
	const float t_right = right_in > 1e-5 ? max(0, size.x + c.z * at.z - at.x) / right_in : 1e9;
	const float t_x = min(t_left, t_right);
	const float t_y = dir.y > 1e-5 ? max(0, size.y - at.y) / dir.y : dir.y < -1e-5 ? max(0, at.y) / -dir.y : 1e9;
	const float t_z = dir.z > 1e-5 ? max(0, size.z - at.z) / dir.z : dir.z < -1e-5 ? max(0, at.z) / -dir.z : 1e9;
	float hit = min(t_x, min(t_y, t_z));
	// the core in the middle, met before the walls
	const float core = (float)((uint)c.w >> 8);
	int core_side = 0;	// 1 a wall across the way in, 2 one along it
	[branch]
	if (core > 0 && size.x > core * 2 + 1 && size.z > core * 2 + 1)
	{
		const float2 inv = rcp(select(abs(dir.xz) < 1e-6, 1e-6, dir.xz));
		const float2 t0 = (core - at.xz) * inv, t1 = (size.xz - core - at.xz) * inv;
		const float2 lo = min(t0, t1), hi = max(t0, t1);
		const float t = max(lo.x, lo.y);
		if (t > 0 && t < min(hi.x, hi.y) && t < hit)
		{
			hit = t;
			core_side = lo.y > lo.x ? 1 : 2;
		}
	}
	float3 met = at + dir * hit;
	const bool flip = (chance & 2) != 0;		// every other room the other way round
	float3 p = float3((met.x - c.y * met.z) / max(1, size.x + (c.z - c.y) * met.z), met.y / size.y, met.z / size.z);
	p = saturate(p);
	if (flip)
		p.x = 1 - p.x;
	const uint repeats = 1 + (((uint)c.w >> 4) & 15);
	const uint repeats_in = b.w > 0 ? clamp((uint)(b.w / own_deep + 0.25), 1, 16) : 1;
	[branch]
	if (repeats_in > 1)
	{
		const float in_it = p.z * repeats_in;
		const uint which = min((uint)in_it, repeats_in - 1);
		p.z = saturate(in_it - which);
		if (which & 1)
			p.z = 1 - p.z;
	}
	[branch]
	if (repeats > 1)
	{
		const float along_it = p.x * repeats;
		const uint which = min((uint)along_it, repeats - 1);
		p.x = saturate(along_it - which);
		if (which & 1)
			p.x = 1 - p.x;
	}
	float2 uv;
	int side;
	float3 n;
	if (core_side > 0)
	{
		// the picture's back wall, as wide as one of the room's repeats or near it
		const float face = (core_side == 1 ? size.x : size.z) - core * 2;
		const uint times = clamp((uint)(face * repeats / size.x + 0.5), 1, 32);
		const float on = saturate(((core_side == 1 ? met.x : met.z) - core) / face) * times;
		const uint which = min((uint)on, times - 1);
		const float u = saturate(on - which);
		side = 4;
		uv = float2((which & 1) ? 1 - u : u, 1 - p.y);
		n = core_side == 1 ? float3(0, 0, dir.z > 0 ? -1 : 1) : float3(dir.x > 0 ? -1 : 1, 0, 0);
	}
	else if (t_z <= t_x && t_z <= t_y)
	{
		if (dir.z > 0)				{ side = 4; uv = float2(p.x, 1 - p.y); n = float3(0, 0, -1); }
		else						{ side = 5; uv = float2(1 - p.x, 1 - p.y); n = float3(0, 0, 1); }
	}
	else if (t_x <= t_y)
	{
		if (p.x < 0.5)				{ side = 0; uv = float2(p.z, 1 - p.y); n = float3(1, 0, 0); }
		else						{ side = 1; uv = float2(1 - p.z, 1 - p.y); n = float3(-1, 0, 0); }
	}
	else if (dir.y > 0)				{ side = 2; uv = float2(p.x, p.z); n = float3(0, -1, 0); }
	else							{ side = 3; uv = float2(p.x, 1 - p.z); n = float3(0, 1, 0); }

	// the mip by how much of the wall a pixel takes in, a picture 256 texels over about 4 metres
	const float dist = away / facing;
	const float wall = texel * (1 + hit / max(dist, 1)) / max(0.25, sqrt(facing));
	const float lod = clamp(log2(max(wall * 256.0 / 157.0, 1e-4)) + bias, 0, 6);
	const float inset = 0.5 * exp2(ceil(lod)) / 256.0;
	uv = clamp(uv, inset, 1 - inset);
	r.colour = gg_rooms.SampleLevel(sampler_linear_clamp, (float2(side, picture) + uv) / float2(6, gg_rows), lod).rgb;

#ifndef ENVMAPRENDERING
	// (#326) what stands in the room, near enough to see into: met by the same ray before the wall is
	// (a floor deeper than one picture has it painted only: the things stand by the room's own depth)
	const float gg_solid = GetFrame().gg_furniture_index >= 0 && repeats_in == 1 && core <= 0 ? saturate((GetFrame().gg_furniture_near - texel) * 4 / max(0.01, GetFrame().gg_furniture_near)) : 0;
	[branch]
	if (gg_solid > 0)
	{
		const float4 lists = gg_table[0].x > 0 ? gg_table[(uint)gg_table[0].x + id] : 0;
		Buffer<float4> gg_things = bindless_buffers_float4[descriptor_index(GetFrame().gg_furniture_index)];
		const float gg_bare = picture < (int)gg_things[0].x ? gg_things[1 + picture].z : 0;
		if (gg_bare > 0 && gg_bare <= gg_rows)
			r.colour = lerp(r.colour, gg_rooms.SampleLevel(sampler_linear_clamp, (float2(side, gg_bare - 1) + uv) / float2(6, gg_rows), lod).rgb, (half)gg_solid);
		const GGThing thing = gg_room_thing(picture, at, dir, size, size.x / repeats, repeats, flip, 0.3937 / sqrt(scale2.y), lists, hit, met, wall);
		r.colour *= lerp(1, thing.shade, (half)gg_solid);
		if (thing.t >= 0)
			r.colour = lerp(r.colour, thing.colour, (half)gg_solid);
		if (thing.t >= 0 && gg_solid > 0.5)
		{
			side = 6;
			met = at + dir * thing.t;
			p = thing.p;
			n = thing.n;
		}
	}
#endif // ENVMAPRENDERING

	// one lamp under the middle of the ceiling, with what the walls hand on; and the daylight, falling off from the window
	const float3 tolamp = (float3(0.5, 0.94, 0.5) - p) * float3(size.x / repeats, size.y, size.z / repeats_in);
	const float d2 = dot(tolamp, tolamp);
	const float reach = size.y * size.y;
	r.light = 0.45 + 1.1 * (side == 2 ? 0.45 : saturate(dot(n, tolamp) / sqrt(max(d2, 1)))) * reach / (d2 + 0.35 * reach);
	// GG (#334): the ray meets a wall where the room has another window: its frame, and through its glass the sky and the ground outside
	[branch]
	if (side != 2 && side != 3 && side != 6 && core_side == 0 && gg_table[0].x > 0)
	{
		const bool gg_side_wall = side < 2;
		const float4 gg_lists = gg_table[(uint)gg_table[0].x + id];
		const uint gg_list = (uint)(gg_side_wall ? (t_left <= t_right ? gg_lists.x : gg_lists.y) : (dir.z > 0 ? gg_lists.z : gg_lists.w));
		const float2 gg_on = float2(gg_side_wall ? met.z : met.x, met.y);
		float gg_in_by = -1e3;	// how far inside the nearest window's edge
		for (uint k = 0; k < (gg_list & 31); k++)
		{
			const float4 w = gg_table[(gg_list >> 5) + k];
			const float2 e = min(gg_on - w.xy, w.zw - gg_on);
			gg_in_by = max(gg_in_by, min(e.x, e.y));
		}
		const float gg_soft = max(wall, 0.05);
		const half gg_frame = (half)saturate(gg_in_by / gg_soft + 0.5);
		r.glass = (half)saturate((gg_in_by - 2.5) / gg_soft + 0.5);	// a frame 6 cm wide
		r.colour = lerp(r.colour, (half3)0.42, gg_frame);
#ifndef ENVMAPRENDERING
		[branch]
		if (r.glass > 0)
		{
			// the sky as it is drawn that way (skyPS_dynamic: tinted to the haze's colour), never below the horizon. Not the sky's
			// probe: at night it holds a sky about three times as bright as the one over the roofs
			const float3 gg_way = normalize(float3(dir_world.x, max(dir_world.y, 0.02 * length(dir_world.xz)), dir_world.z));
			[branch]
			if (GetFrame().options & OPTION_BIT_REALISTIC_SKY)
				r.outside = (half3)GetDynamicSkyColor(gg_way, false, false, true);
			else if (GetScene().globalprobe >= 0)
				r.outside = bindless_cubemaps_half4[descriptor_index(GetScene().globalprobe)].SampleLevel(sampler_linear_clamp, gg_way, 1).rgb;
			r.outside = lerp(r.outside, (half3)GetHorizonColor(), (half)saturate(GetWeather().gg_fog_opacity)) * 0.8;
		}
#endif // ENVMAPRENDERING
	}

	const float2 from = normalize(float2(dot(out_of.xz, along), dot(out_of.xz, in_to)));
	r.day = 0.5 / (1 + 4 * saturate(-dot(met.xz - at.xz, from) / max(1, abs(from.x) * size.x + abs(from.y) * size.z)));
	return r;
}

#endif // WI_GG_ROOMS_HF
