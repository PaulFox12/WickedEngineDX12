#ifndef WI_GG_ROOMS_HF
#define WI_GG_ROOMS_HF

// GG: rooms behind the windows (#310; MaterialComponent::GG_ROOMS). A room is a box in the building's own space, kept with its mesh
// (GeometrySubresource gg_vb_rooms, made by GGWindowRooms.h from what the building's DBO holds), three float4 each:
//   its front left floor corner as seen from its street x, y, z; its picture's row + 1 (0 by the pane's kind)
//   the way along its front wall to the right x, z; how wide; how deep (0 the picture's own depth)
//   how high; how far its left and its right wall lean over a unit of depth (0 square to the front); its number, 0 to 15, + 16 for
//   each time more than once its picture repeats along its width: a cafe or a hall wider than a picture is one room, every other
//   repeat the other way round so they join, a lamp in each and no wall between
// A pane's second coordinates only name its room, (number of the box + 0.5) / 4096, box 0 none: where the eye's ray meets the pane says
// the rest, so a room is the same one from every window that looks into it, whichever way that window faces, and the wall between two
// rooms one wall from both. The ray is followed in to the wall, floor or ceiling it meets, and that is looked up in FrameCB
// gg_rooms_index's picture: a room a row, its left wall, right wall, ceiling, floor, back wall and front wall (from the inside) across,
// the front wall's alpha the room's depth / 2048 (1 the engine's own). The pane's kind is its row of the 16 in the windows' own
// pictures, and counts only while the room names no picture itself. The windows' own colour picture's alpha is how bare the glass is:
// 0 a painted frame or curtain, which stays. Nothing here is geometry: it costs a pixel of a lit window three texture reads.

struct GGRoom
{
	half3 colour;	// what is seen in the room, its walls' own colour
	half light;		// how much of its lamp reaches there, 1 on the room's average
	half day;		// how much of the window's daylight reaches there
	half blend;		// 0 the pane as it was: no room, a blind or a curtain, or too far off to see into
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
	const float deep = b.w > 0 ? b.w : gg_own < 0.995 ? max(40, gg_own * 2048) : picture == 7 ? 280 : picture == 6 ? 220 : 160 + 12 * (chance & 3);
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
	const float hit = min(t_x, min(t_y, t_z));
	const float3 met = at + dir * hit;
	const bool flip = (chance & 2) != 0;		// every other room the other way round
	float3 p = float3((met.x - c.y * met.z) / max(1, size.x + (c.z - c.y) * met.z), met.y / size.y, met.z / size.z);
	p = saturate(p);
	if (flip)
		p.x = 1 - p.x;
	const uint repeats = 1 + ((uint)c.w >> 4);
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
	if (t_z <= t_x && t_z <= t_y)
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

	// one lamp under the middle of the ceiling, with what the walls hand on; and the daylight, falling off from the window
	const float3 tolamp = (float3(0.5, 0.94, 0.5) - p) * float3(size.x / repeats, size.yz);
	const float d2 = dot(tolamp, tolamp);
	const float reach = size.y * size.y;
	r.light = 0.45 + 1.1 * (side == 2 ? 0.45 : saturate(dot(n, tolamp) / sqrt(max(d2, 1)))) * reach / (d2 + 0.35 * reach);
	const float2 from = normalize(float2(dot(out_of.xz, along), dot(out_of.xz, in_to)));
	r.day = 0.5 / (1 + 4 * saturate(-dot(met.xz - at.xz, from) / max(1, abs(from.x) * size.x + abs(from.y) * size.z)));
	return r;
}

#endif // WI_GG_ROOMS_HF
