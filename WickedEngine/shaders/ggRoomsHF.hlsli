#ifndef WI_GG_ROOMS_HF
#define WI_GG_ROOMS_HF

// GG: rooms behind the windows (#310; MaterialComponent::GG_ROOMS, a mesh whose DBO holds a sixth set of texture coordinates). A
// pane's second coordinates run over the whole room it belongs to: the fraction of u across it from its left wall as seen from
// the street, v up it from the floor, u's whole part the room's number (0 to 15), u under 0 no room. The view is followed in
// through the pane to the wall, floor or ceiling it meets, and that is looked up in FrameCB gg_rooms_index's picture: 8 rooms
// down, their left wall, right wall, ceiling, floor and back wall across. The pane's kind is its row of the 16 in the windows'
// own pictures. Nothing here is geometry: it costs a pixel of a lit window two texture reads.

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

// away the eye's distance to the pane's plane, origin the building's place, N out of the wall, dir the eye's own ray (from the
// view's corners: the world's floats are too coarse for its slope across a pixel), room the second coordinates, kind the window's
// place in the windows' picture
GGRoom gg_room(in float away, in float3 origin, in float3 N, in float3 dir_world, in float2 room, in float2 kind_uv, in float bias)
{
	GGRoom r = (GGRoom)0;
	const float2 droom_x = ddx_coarse(room), droom_y = ddy_coarse(room);
	const float3 V = -dir_world;
	const float3 pane = dir_world / min(-0.0001, dot(dir_world, N)) * -1;	// where the ray meets the pane, for a plane 1 away
	const float3 dlocal_x = ddx_coarse(pane) * away, dlocal_y = ddy_coarse(pane) * away;
	const uint kind = (uint)clamp(kind_uv.y * 16, 0, 15);
	const uint number = (uint)max(0, floor(room.x));
	const uint chance = (number * 7u + (uint)abs(round(origin.x * 0.25)) * 3u + (uint)abs(round(origin.z * 0.25)) * 5u) & 15u;
	const int picture = gg_room_picture(kind, chance);
	const float facing = dot(V, N);
	if (room.x < 0 || picture < 0 || facing < 0.02 || abs(N.y) > 0.5)
		return r;

	// the wall's own right (as seen from the street) and up, and the room's size from how fast its coordinates run along them
	const float3 right = normalize(cross(float3(0, 1, 0), -N));
	const float3 up = cross(-N, right);
	const float2 across = float2(dot(dlocal_x, right), dot(dlocal_y, right));
	const float2 high = float2(dot(dlocal_x, up), dot(dlocal_y, up));
	const float2 du = float2(droom_x.x, droom_y.x), dv = float2(droom_x.y, droom_y.y);
	const float texel = sqrt(max(dot(across, across), dot(high, high)));	// units a pixel
	if (dot(du, du) <= 0 || dot(dv, dv) <= 0)
		return r;
	const float3 size = float3(
		clamp(sqrt(dot(across, across) / dot(du, du)), 40, 1200),
		clamp(sqrt(dot(high, high) / dot(dv, dv)), 60, 400),
		picture == 7 ? 280 : picture == 6 ? 220 : 160 + 12 * (chance & 3));
	r.blend = saturate((size.y / max(texel, 0.0001) - 10) / 20);	// a storey under 10 pixels high as before, from 30 all of it
	if (r.blend <= 0)
		return r;

	// from the pane into the room, in the room's own measure: x across, y up, z in
	const bool flip = (chance & 2) != 0;		// every other room the other way round
	float3 at = float3(frac(room.x), saturate(room.y), 0);
	float3 dir = float3(dot(-V, right), dot(-V, up), facing) / size;
	if (flip) { at.x = 1 - at.x; dir.x = -dir.x; }
	const float3 ends = float3(dir.x > 0 ? 1 - at.x : -at.x, dir.y > 0 ? 1 - at.y : -at.y, 1);
	const float3 t = float3(abs(dir.x) < 1e-7 ? 1e9 : ends.x / dir.x, abs(dir.y) < 1e-7 ? 1e9 : ends.y / dir.y, 1 / dir.z);
	const float hit = min(t.x, min(t.y, t.z));
	const float3 p = saturate(at + dir * hit);
	float2 uv;
	int side;
	float3 n;
	if (t.z <= t.x && t.z <= t.y)	{ side = 4; uv = float2(p.x, 1 - p.y); n = float3(0, 0, -1); }
	else if (t.x <= t.y)
	{
		if (dir.x < 0)				{ side = 0; uv = float2(p.z, 1 - p.y); n = float3(1, 0, 0); }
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
	r.colour = bindless_textures[descriptor_index(GetFrame().gg_rooms_index)].SampleLevel(sampler_linear_clamp, (float2(side, picture) + uv) / float2(6, 8), lod).rgb;

	// one lamp under the middle of the ceiling, with what the walls hand on; and the daylight, falling off from the window
	const float3 tolamp = (float3(0.5, 0.94, 0.5) - p) * size;
	const float d2 = dot(tolamp, tolamp);
	const float reach = size.y * size.y;
	r.light = 0.45 + 1.1 * (side == 2 ? 0.45 : saturate(dot(n, tolamp) / sqrt(max(d2, 1)))) * reach / (d2 + 0.35 * reach);
	r.day = 0.5 / (1 + 4 * p.z);
	return r;
}

#endif // WI_GG_ROOMS_HF
