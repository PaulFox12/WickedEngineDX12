#pragma once
#include "CommonInclude.h"
#include "wiPrimitive.h"

namespace wi
{
	// Simple fast update BVH
	//	https://jacco.ompf2.com/2022/04/13/how-to-build-a-bvh-part-1-basics/
	struct BVH
	{
		struct Node
		{
			wi::primitive::AABB aabb;
			uint32_t left = 0;
			uint32_t offset = 0;
			uint32_t count = 0;
			constexpr bool isLeaf() const { return count > 0; }
		};
		wi::vector<Node> nodes;
		wi::vector<uint32_t> leaf_indices;
		uint32_t node_count = 0;

		constexpr bool IsValid() const { return node_count > 0; }

		// Completely rebuilds tree from scratch
		void Build(const wi::primitive::AABB* aabbs, uint32_t aabb_count)
		{
			node_count = 0;

			if (aabb_count == 0)
			{
				nodes.clear();
				leaf_indices.clear();
				return;
			}

			nodes.resize(aabb_count * 2 - 1);
			leaf_indices.resize(aabb_count);

			Node& node = nodes[node_count++];
			node = {};
			node.count = aabb_count;
			for (uint32_t i = 0; i < aabb_count; ++i)
			{
				node.aabb = wi::primitive::AABB::Merge(node.aabb, aabbs[i]);
				leaf_indices[i] = i;
			}
			Subdivide(0, aabbs);
		}

		// Updates the AABBs, but doesn't modify the tree structure (fast update mode) 
		void Update(const wi::primitive::AABB* aabbs, uint32_t aabb_count)
		{
			if (node_count == 0)
				return;
			if (aabb_count == 0)
				return;
			if (aabb_count != (uint32_t)leaf_indices.size())
				return;

			for (uint32_t i = node_count - 1; i > 0; --i)
			{
				Node& node = nodes[i];
				node.aabb = wi::primitive::AABB();
				if (node.isLeaf())
				{
					for (uint32_t j = 0; j < node.count; ++j)
					{
						node.aabb = wi::primitive::AABB::Merge(node.aabb, aabbs[leaf_indices[node.offset + j]]);
					}
				}
				else
				{
					node.aabb = wi::primitive::AABB::Merge(node.aabb, nodes[node.left].aabb);
					node.aabb = wi::primitive::AABB::Merge(node.aabb, nodes[node.left + 1].aabb);
				}
			}
		}

		// Intersect with a primitive shape and return the closest hit
		template <typename T>
		void Intersects(
			const T& primitive,
			uint32_t nodeIndex,
			const std::function<void(uint32_t index)>& callback
		) const
		{
			if (node_count == 0)
				return;
			const Node& node = nodes[nodeIndex];
			if (!node.aabb.intersects(primitive))
				return;
			if (node.isLeaf())
			{
				for (uint32_t i = 0; i < node.count; ++i)
				{
					callback(leaf_indices[node.offset + i]);
				}
			}
			else
			{
				Intersects(primitive, node.left, callback);
				Intersects(primitive, node.left + 1, callback);
			}
		}

		// Returning true from callback will immediately exit the whole search
		template <typename T>
		bool IntersectsFirst(
			const T& primitive,
			const std::function<bool(uint32_t index)>& callback
		) const
		{
			if (node_count == 0)
				return false;
			uint32_t stack[64];
			uint32_t count = 0;
			stack[count++] = 0; // push node 0
			while (count > 0 && (count < (arraysize(stack) - 1)))
			{
				const uint32_t nodeIndex = stack[--count];
				const Node& node = nodes[nodeIndex];
				if (!node.aabb.intersects(primitive))
					continue;
				if (node.isLeaf())
				{
					for (uint32_t i = 0; i < node.count; ++i)
					{
						if (callback(leaf_indices[node.offset + i]))
							return true;
					}
				}
				else
				{
					stack[count++] = node.left;
					stack[count++] = node.left + 1;
				}
			}
			return false;
		}

	private:
		void UpdateNodeBounds(uint32_t nodeIndex, const wi::primitive::AABB* leaf_aabb_data)
		{
			Node& node = nodes[nodeIndex];
			node.aabb = {};
			for (uint32_t i = 0; i < node.count; ++i)
			{
				uint32_t offset = node.offset + i;
				uint32_t index = leaf_indices[offset];
				node.aabb = wi::primitive::AABB::Merge(node.aabb, leaf_aabb_data[index]);
			}
		}

		void Subdivide(uint32_t nodeIndex, const wi::primitive::AABB* leaf_aabb_data)
		{
			Node& node = nodes[nodeIndex];
			if (node.count <= 2)
				return;

			XMFLOAT3 extent = node.aabb.getHalfWidth();
			XMFLOAT3 min = node.aabb.getMin();
			int axis = 0;
			if (extent.y > extent.x) axis = 1;
			if (extent.z > ((float*)&extent)[axis]) axis = 2;
			float splitPos = ((float*)&min)[axis] + ((float*)&extent)[axis] * 0.5f;

			// in-place partition
			int i = node.offset;
			int j = i + node.count - 1;
			while (i <= j)
			{
				XMFLOAT3 center = leaf_aabb_data[leaf_indices[i]].getCenter();
				float value = ((float*)&center)[axis];

				if (value < splitPos)
				{
					i++;
				}
				else
				{
					std::swap(leaf_indices[i], leaf_indices[j--]);
				}
			}

			// abort split if one of the sides is empty
			int leftCount = i - node.offset;
			if (leftCount == 0 || leftCount == node.count)
				return;

			// create child nodes
			uint32_t left_child_index = node_count++;
			uint32_t right_child_index = node_count++;
			node.left = left_child_index;
			nodes[left_child_index] = {};
			nodes[left_child_index].offset = node.offset;
			nodes[left_child_index].count = leftCount;
			nodes[right_child_index] = {};
			nodes[right_child_index].offset = i;
			nodes[right_child_index].count = node.count - leftCount;
			node.count = 0;
			UpdateNodeBounds(left_child_index, leaf_aabb_data);
			UpdateNodeBounds(right_child_index, leaf_aabb_data);

			// recurse
			Subdivide(left_child_index, leaf_aabb_data);
			Subdivide(right_child_index, leaf_aabb_data);
		}
	};

	// GGMAX (#300): a mesh's triangle tree in about a fifth of the memory the BVH above and its box a triangle took (132 bytes
	// a triangle and more): the triangle's own box is not kept, a leaf holds up to 8 triangles, split where the surface area
	// cost is least, and the nodes are 32 bytes in an array made to size. The answers are the same: every triangle whose leaf the
	// shape meets is given to the callback, as before
	struct TriangleBVH
	{
		using AABB = wi::primitive::AABB;
		// layerMask: the first child (the second beside it), or a leaf's first entry in triangles; userdata: a leaf's triangles, 0 inside
		wi::vector<AABB> nodes;
		wi::vector<uint32_t> triangles; // the subset (from first_subset) over the triangle's number in it (triangle_bits)
		uint32_t first_subset = 0;
		uint32_t triangle_bits = 31;

		bool IsValid() const { return !nodes.empty(); }
		size_t GetMemoryUsage() const { return nodes.capacity() * sizeof(AABB) + triangles.capacity() * sizeof(uint32_t); }
		void Decode(uint32_t index, uint32_t& subsetIndex, uint32_t& triangleIndex) const
		{
			subsetIndex = first_subset + (index >> triangle_bits);
			triangleIndex = index & ((1u << triangle_bits) - 1u);
		}

		// a box a triangle: layerMask the triangle's number in its subset, userdata the subset
		void Build(const AABB* boxes, uint32_t count, uint32_t firstSubset, uint32_t subsetCount)
		{
			nodes = {};
			triangles = {};
			if (boxes == nullptr || count == 0)
				return;
			first_subset = firstSubset;
			uint32_t subset_bits = 1;
			while (subset_bits < 31 && (1ull << subset_bits) < subsetCount)
				subset_bits++;
			triangle_bits = 32 - subset_bits;

			struct Task { uint32_t node, begin, count, depth; };
			wi::vector<uint32_t> order(count);
			wi::vector<XMFLOAT3> centres(count);
			for (uint32_t i = 0; i < count; ++i)
			{
				if (boxes[i].layerMask >= (1u << triangle_bits))
					return; // more triangles in a subset than the number holds: no tree, every triangle tested as without one
				order[i] = i;
				centres[i] = boxes[i].getCenter();
			}
			wi::vector<AABB> made;
			made.reserve(count);
			made.push_back(Bounds(boxes, order.data(), count));
			wi::vector<Task> tasks;
			tasks.push_back({ 0, 0, count, 0 });
			while (!tasks.empty())
			{
				const Task task = tasks.back();
				tasks.pop_back();
				uint32_t* items = order.data() + task.begin;
				const uint32_t left = Split(boxes, centres.data(), items, task.count, made[task.node], task.depth);
				if (left == 0)
				{
					made[task.node].layerMask = task.begin;
					made[task.node].userdata = task.count;
					continue;
				}
				const uint32_t child = (uint32_t)made.size();
				made[task.node].layerMask = child;
				made[task.node].userdata = 0;
				made.push_back(Bounds(boxes, items, left));
				made.push_back(Bounds(boxes, items + left, task.count - left));
				tasks.push_back({ child, task.begin, left, task.depth + 1 });
				tasks.push_back({ child + 1, task.begin + left, task.count - left, task.depth + 1 });
			}
			nodes = wi::vector<AABB>(made.begin(), made.end());
			triangles.resize(count);
			for (uint32_t i = 0; i < count; ++i)
			{
				const AABB& box = boxes[order[i]];
				triangles[i] = ((box.userdata - firstSubset) << triangle_bits) | box.layerMask;
			}
		}

		// every triangle whose leaf's box the shape meets
		template <typename T, typename F>
		void Intersects(const T& primitive, const F& callback) const
		{
			IntersectsFirst(primitive, [&](uint32_t index) { callback(index); return false; });
		}

		// the same, stopped by the first callback that returns true
		template <typename T, typename F>
		bool IntersectsFirst(const T& primitive, const F& callback) const
		{
			if (nodes.empty())
				return false;
			uint32_t stack[STACK];
			uint32_t count = 0;
			stack[count++] = 0;
			while (count > 0)
			{
				const AABB& node = nodes[stack[--count]];
				if (!node.intersects(primitive))
					continue;
				if (node.userdata > 0)
				{
					for (uint32_t i = 0; i < node.userdata; ++i)
					{
						if (callback(triangles[node.layerMask + i]))
							return true;
					}
				}
				else
				{
					stack[count++] = node.layerMask + 1;
					stack[count++] = node.layerMask;
				}
			}
			return false;
		}

	private:
		// past MAX_COST_DEPTH a node is halved by count, so a tree of 2^32 triangles is no deeper than the stack
		static constexpr uint32_t STACK = 96;
		static constexpr uint32_t MAX_COST_DEPTH = 56;
		static constexpr uint32_t MAX_LEAF = 8;
		static constexpr uint32_t BINS = 12;

		static AABB Bounds(const AABB* boxes, const uint32_t* items, uint32_t count)
		{
			AABB box;
			for (uint32_t i = 0; i < count; ++i)
				box = AABB::Merge(box, boxes[items[i]]);
			return box;
		}
		static float HalfArea(const AABB& box)
		{
			const float x = box._max.x - box._min.x, y = box._max.y - box._min.y, z = box._max.z - box._min.z;
			return x * y + y * z + z * x;
		}

		// orders items so the first part is the left child's and returns how many it holds, 0 for a leaf
		static uint32_t Split(const AABB* boxes, const XMFLOAT3* centres, uint32_t* items, uint32_t count, const AABB& bounds, uint32_t depth)
		{
			if (count <= 2)
				return 0;
			XMFLOAT3 lo = centres[items[0]], hi = lo;
			for (uint32_t i = 1; i < count; ++i)
			{
				lo = wi::math::Min(lo, centres[items[i]]);
				hi = wi::math::Max(hi, centres[items[i]]);
			}
			int bestAxis = -1;
			uint32_t bestBin = 0;
			float bestCost = std::numeric_limits<float>::max();
			for (int axis = 0; axis < 3 && depth < MAX_COST_DEPTH; ++axis)
			{
				const float from = (&lo.x)[axis];
				const float extent = (&hi.x)[axis] - from;
				if (!(extent > 0))
					continue;
				const float scale = (float)BINS / extent;
				AABB box[BINS];
				uint32_t number[BINS] = {};
				for (uint32_t i = 0; i < count; ++i)
				{
					const uint32_t bin = std::min(BINS - 1, (uint32_t)std::max(0.0f, ((&centres[items[i]].x)[axis] - from) * scale));
					box[bin] = AABB::Merge(box[bin], boxes[items[i]]);
					number[bin]++;
				}
				float rightCost[BINS] = {};
				AABB sum;
				uint32_t n = 0;
				for (uint32_t bin = BINS - 1; bin > 0; --bin)
				{
					sum = AABB::Merge(sum, box[bin]);
					n += number[bin];
					rightCost[bin] = n > 0 ? HalfArea(sum) * n : -1.0f;
				}
				sum = AABB();
				n = 0;
				for (uint32_t bin = 1; bin < BINS; ++bin)
				{
					sum = AABB::Merge(sum, box[bin - 1]);
					n += number[bin - 1];
					if (n == 0 || rightCost[bin] < 0)
						continue;
					const float cost = HalfArea(sum) * n + rightCost[bin];
					if (cost < bestCost)
					{
						bestCost = cost;
						bestAxis = axis;
						bestBin = bin;
					}
				}
			}
			// a leaf where testing its triangles costs no more than two more boxes and what lies in them (a box a triangle's cost)
			const float area = HalfArea(bounds);
			if (count <= MAX_LEAF && (bestAxis < 0 || area <= 0 || 2.0f + bestCost / area >= (float)count))
				return 0;
			if (bestAxis >= 0)
			{
				const float from = (&lo.x)[bestAxis];
				const float scale = (float)BINS / ((&hi.x)[bestAxis] - from);
				uint32_t* middle = std::partition(items, items + count, [&](uint32_t item) {
					return std::min(BINS - 1, (uint32_t)std::max(0.0f, ((&centres[item].x)[bestAxis] - from) * scale)) < bestBin;
				});
				const uint32_t left = (uint32_t)(middle - items);
				if (left > 0 && left < count)
					return left;
			}
			// no plane parts them (their middles in one place, or a tree grown too deep): halved as they come
			return count / 2;
		}
	};
}
