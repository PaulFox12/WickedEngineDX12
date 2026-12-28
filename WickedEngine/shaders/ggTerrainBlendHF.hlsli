#ifndef GG_TERRAIN_BLEND_HF
#define GG_TERRAIN_BLEND_HF
// GG: a model's foot worked into the ground it stands on (an .fpe's terrainblend = <height>, MaterialComponent's
// blend_with_terrain_height on SHADERTYPE_PBR_TERRAINBLENDED): the terrain's own baked colour, bumps and surface over the
// lowest part of it, its edge ragged. The ground is GameGuru's as drawn: the fine sculpted tiles (#294) where there are any,
// else the chunk's 2 m points. One function for the drawn picture (objectHF) and the surface pass (surfaceHF), so they agree

struct GGGround
{
	half blend;			// how much of the ground (0 none, 1 all)
	half4 baseColor;
	half4 surfaceMap;	// the ground's own factors in it
	half3 emissive;
	half3 N;			// its normal with its bumps, in the world
};

// the drawn ground at a place on a chunk (uv 0 to 1 over it): its height and normal; false with none known
bool gg_ground_height(in ShaderTerrain terrain, in ShaderTerrainChunk chunk, float2 uv, out float height, out float3 normal)
{
	height = 0;
	normal = float3(0, 1, 0);
	const float2 at = uv * GG_TERRAIN_FINE_SIDE;
	const uint2 tile = min((uint2)at, GG_TERRAIN_FINE_SIDE - 1);
	const uint fine = chunk.gg_fine_cells > 0 ? chunk.gg_fine[tile.y * GG_TERRAIN_FINE_SIDE + tile.x] : ~0u;
	[branch]
	if (fine != ~0u)
	{
		Buffer<float4> ground = bindless_buffers_float4[NonUniformResourceIndex(descriptor_index((int)fine))];
		const int cells = (int)chunk.gg_fine_cells;
		const float2 c = clamp((at - tile) * cells, 0, cells - 0.001);
		const int2 i = (int2)c;
		const float2 f = c - i;
		const int w = cells + 1, v = i.y * w + i.x;
		const float h00 = ground[v].y, h10 = ground[v + 1].y, h01 = ground[v + w].y, h11 = ground[v + w + 1].y;
		// the tile's own two triangles
		height = f.x + f.y <= 1 ? h00 + f.x * (h10 - h00) + f.y * (h01 - h00) : h11 + (1 - f.x) * (h01 - h11) + (1 - f.y) * (h10 - h11);
		normal = normalize(float3(lerp(h00 - h10, h01 - h11, f.y), terrain.chunk_size / (GG_TERRAIN_FINE_SIDE * cells), lerp(h00 - h01, h10 - h11, f.x)));
		return true;
	}
	[branch]
	if (chunk.heightmap < 0)
		return false;
	Texture2D heights = bindless_textures[NonUniformResourceIndex(descriptor_index(chunk.heightmap))];
	uint2 dim;
	heights.GetDimensions(dim.x, dim.y);
	const float2 c = saturate(uv) * (dim - 1.0);
	const int2 i = min((int2)c, (int2)dim - 2);
	const float2 f = c - i;
	const float range = terrain.max_height - terrain.min_height;
	const float h00 = heights.Load(int3(i, 0)).r * range, h10 = heights.Load(int3(i + int2(1, 0), 0)).r * range;
	const float h01 = heights.Load(int3(i + int2(0, 1), 0)).r * range, h11 = heights.Load(int3(i + int2(1, 1), 0)).r * range;
	height = terrain.min_height + lerp(lerp(h00, h10, f.x), lerp(h01, h11, f.x), f.y);
	normal = normalize(float3(lerp(h00 - h10, h01 - h11, f.y), terrain.chunk_size / (dim.x - 1.0), lerp(h00 - h01, h10 - h11, f.x)));
	return true;
}

// the ground in front of the model at a point of it: the terrain under a wall often climbs steeply just inside it, hidden, and
// that is no ground the model stands on (its texture is stretched, and the blend would follow it up the wall). So where it is
// steep under the point, the height is the open ground's half a metre and a metre out, carried on to the wall
#define GG_GROUND_OUT 20.0

// the ground at a point P of the model (N its own normal, P_dx and P_dy its steps to the next pixels), height_rcp 1 / how far
// up the ground reaches
GGGround gg_terrain_ground(in float3 P, in float3 N, in float3 P_dx, in float3 P_dy, in float height_rcp, in SamplerState sam)
{
	GGGround ground = (GGGround)0;
	const ShaderTerrain terrain = GetScene().terrain;
	[branch]
	if (terrain.chunk_buffer < 0 || terrain.chunk_size <= 0)
		return ground;
	const float2 corner = terrain.center_chunk_pos.xz;
	const int2 chunk_coord = (int2)floor((P.xz - corner) / terrain.chunk_size);
	[branch]
	if (any(abs(chunk_coord) > terrain.chunk_buffer_range))
		return ground;
	const uint chunk_idx = flatten2D(chunk_coord + terrain.chunk_buffer_range, terrain.chunk_buffer_range * 2 + 1);
	const ShaderTerrainChunk chunk = bindless_structured_terrain_chunks[NonUniformResourceIndex(descriptor_index(terrain.chunk_buffer))][chunk_idx];
	const float2 chunk_min = corner + chunk_coord * terrain.chunk_size;
	float height;
	float3 normal;
	[branch]
	if (!gg_ground_height(terrain, chunk, saturate((P.xz - chunk_min) / terrain.chunk_size), height, normal))
		return ground;
	// under the point is the highest the ground can count as here
	[branch]
	if ((P.y - height) * height_rcp >= 1.6)
		return ground;
	const float2 out_dir = length(N.xz) > 0.01 ? normalize(N.xz) : 0;
	[branch]
	if (normal.y < 0.8 && any(out_dir))
	{
		float h1, h2;
		float3 n1, n2;
		gg_ground_height(terrain, chunk, saturate((P.xz + out_dir * GG_GROUND_OUT - chunk_min) / terrain.chunk_size), h1, n1);
		gg_ground_height(terrain, chunk, saturate((P.xz + out_dir * GG_GROUND_OUT * 2 - chunk_min) / terrain.chunk_size), h2, n2);
		const float front = h1 + clamp(h1 - h2, -GG_GROUND_OUT, GG_GROUND_OUT * 0.8);
		if (front < height)
		{
			height = front;
			normal = n1.y > n2.y ? n1 : n2;
		}
	}

	// how far over it, the edge ragged by the place (all ground where they meet)
	const float over = max(0, P.y - height) * height_rcp;
	[branch]
	if (over >= 1.6)
		return ground;
	const float ragged = noise_gradient_3D(P * 0.06) * 0.6 + noise_gradient_3D(P * 0.23) * 0.3;
	ground.blend = (half)(1 - smoothstep(0.3, 1.0, over + ragged * saturate(over * 4)));
	[branch]
	if (ground.blend <= 0)
		return ground;

	// its picture carried on up the model: a step up it is a step on under it, so nothing is mirrored at the join, and on a sloping
	// foot the two add up where a step back out would cancel its own and smear
	const float2 away = P.y > height ? -out_dir * saturate(5 - 5 * N.y) : 0;
	const float2 ground_uv = saturate((P.xz + away * (P.y - height) - chunk_min) / terrain.chunk_size);
	const ShaderMaterial material = load_material(chunk.materialID);
	const float2 at = mad(ground_uv, material.texMulAdd.xy, material.texMulAdd.zw);
	const float4 at_dx = ((P_dx.xz + away * P_dx.y) / terrain.chunk_size * material.texMulAdd.xy).xyxy;
	const float4 at_dy = ((P_dy.xz + away * P_dy.y) / terrain.chunk_size * material.texMulAdd.xy).xyxy;

	ground.baseColor = material.GetBaseColor();
	[branch]
	if (material.textures[BASECOLORMAP].IsValid())
		ground.baseColor *= (half4)material.textures[BASECOLORMAP].SampleGrad(sam, at.xyxy, at_dx, at_dy);
	ground.surfaceMap = 1;
	[branch]
	if (material.textures[SURFACEMAP].IsValid())
		ground.surfaceMap = (half4)material.textures[SURFACEMAP].SampleGrad(sam, at.xyxy, at_dx, at_dy);
	if (GetFrame().gg_ground_depth >= 0)
		ground.surfaceMap.a = 0.004; // #237: the ground's height is in its alpha
	ground.surfaceMap.gba *= half3(material.GetRoughness(), material.GetMetalness(), material.GetReflectance());
	ground.emissive = material.GetEmissive();
	[branch]
	if (material.textures[EMISSIVEMAP].IsValid())
		ground.emissive *= (half3)material.textures[EMISSIVEMAP].SampleGrad(sam, at.xyxy, at_dx, at_dy).rgb;

	// its bumps: the chunk's texture runs u along x and v along z, its tangent x, its bitangent down z
	float3 bumped = normal;
	[branch]
	if (material.textures[NORMALMAP].IsValid())
	{
		const float2 b = material.textures[NORMALMAP].SampleGrad(sam, at.xyxy, at_dx, at_dy).rg * 2 - 1;
		const float3 T = normalize(float3(1, -normal.x / max(0.01, normal.y), 0));
		const float3 B = normalize(float3(0, normal.z / max(0.01, normal.y), -1));
		bumped = normalize(lerp(normal, T * b.x + B * b.y + normal, material.GetNormalMapStrength()));
	}
	ground.N = (half3)bumped;
	return ground;
}

#endif // GG_TERRAIN_BLEND_HF
