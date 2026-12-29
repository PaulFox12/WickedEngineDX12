#pragma once
// GG (#332): the scene's objects kept by where they stand, so that what looks for the objects near something (a lamp's shadow, the view, a ray) looks
// only there and not through every box in the world. Cells of 4096 units (104 m) by the middle of an object's box, 8 x 8 of them to a block; a cell's
// box and a block's hold all their objects' boxes. What is larger than two cells, parked far outside the world or without a box is kept apart and
// always looked at. Made of Scene::aabb_objects alone, by index: an entry is where its box is, whichever object holds the slot.
// Near() gives the indices whose boxes pass a test in ascending order, the same as a walk over all of them would find: the test must hold for a box
// wherever it holds for one inside it. gg_object_cells: 0 the walk over all, 1 by the cells, 2 both, compared (harness SET_OBJECTCELLS).
#include "wiPrimitive.h"
#include "wiVector.h"
#include "wiUnorderedMap.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <shared_mutex>

namespace wi::scene
{
	// #331 (wiScene.h's gg_far_rest): an object that stands still further from the eye than gg_object_far_from is worked out whole one frame in
	// gg_object_far_turns and left as it is in between: 0 every object whole each frame as before, 1 on, 2 whole and compared: gg_far_late
	// counts what changed while it would have been left, found up to that many frames late (harness SET_OBJECTFAR)
	inline int gg_object_far = 1;
	inline float gg_object_far_from = 12000.0f;
	inline uint32_t gg_object_far_turns = 8;
	inline std::atomic<unsigned long long> gg_far_checked{ 0 }, gg_far_late{ 0 }, gg_far_left_total{ 0 }, gg_far_updates{ 0 }, gg_far_wakes{ 0 }; // wakes: updates with all worked out whole, a mesh's records having moved
	inline std::atomic<unsigned int> gg_far_late_what{ 0 }, gg_far_left_last{ 0 };
	inline int gg_object_cells = 1;
	inline std::atomic<unsigned long long> gg_cells_calls{ 0 }, gg_cells_boxes{ 0 }, gg_cells_checked{ 0 }, gg_cells_missed{ 0 }, gg_cells_extra{ 0 }, gg_cells_wide{ 0 }; // wide: asked for so much that the walk over all is quicker
	inline std::atomic<unsigned int> gg_cells_set{ 0 }; // boxes put in another place, last update

	// the indices found, or every index below count
	struct GGObjectList
	{
		wi::vector<uint32_t> list;
		size_t count = 0;
		bool all = true;
		inline size_t size() const { return all ? count : list.size(); }
		inline size_t operator[](size_t k) const { return all ? k : (size_t)list[k]; }
	};

	struct GGObjectCells
	{
		using AABB = wi::primitive::AABB;
		static constexpr float cell_size = 4096.0f;
		static constexpr uint32_t none = ~0u;
		static constexpr size_t wide = ~(size_t)0;

		struct Cell
		{
			AABB box;
			wi::vector<uint32_t> objects;
			uint32_t block = 0;
			bool dirty = false;
		};
		struct Block
		{
			AABB box;
			wi::vector<uint32_t> cells;
			bool dirty = false;
		};
		wi::vector<Cell> cells;			// cell 0 what is kept apart
		wi::vector<Block> blocks;
		wi::vector<uint32_t> cell_of;	// by the object's index
		wi::vector<uint32_t> place_of;	// where in its cell's list
		wi::vector<uint32_t> dirty_cells, dirty_blocks;
		wi::unordered_map<uint64_t, uint32_t> cell_at, block_at;
		bool valid = false;
		mutable std::shared_mutex lock;

		GGObjectCells() = default;
		GGObjectCells(const GGObjectCells&) {}								// a copied or moved scene makes its own
		GGObjectCells& operator=(const GGObjectCells&) { Clear(); return *this; }

		void Clear()
		{
			std::unique_lock<std::shared_mutex> l(lock);
			Reset();
		}

		// one box per index, changed those whose box isn't what it was at the last update (more than those is fine)
		void Update(const wi::vector<AABB>& boxes, const uint32_t* changed, size_t changed_count)
		{
			std::unique_lock<std::shared_mutex> l(lock);
			if (gg_object_cells == 0) { if (valid) Reset(); return; }
			if (!valid)
			{
				Reset();
				cells.resize(1);
				valid = true;
			}
			const size_t had = cell_of.size();
			while (cell_of.size() > boxes.size()) Pop();
			unsigned int set = 0;
			for (size_t k = 0; k < changed_count; ++k)
				if (changed[k] < cell_of.size() && changed[k] < had) { Set(changed[k], boxes[changed[k]]); set++; }
			for (size_t i = cell_of.size(); i < boxes.size(); ++i) { Push(boxes[i]); set++; }
			gg_cells_set.store(set, std::memory_order_relaxed);
			Tighten(boxes);
		}

		// an object taken out between updates: the last one took its slot (boxes as they are after it)
		void Removed(size_t slot, const wi::vector<AABB>& boxes)
		{
			std::unique_lock<std::shared_mutex> l(lock);
			if (!valid) return;
			while (cell_of.size() > boxes.size()) Pop();
			if (slot < cell_of.size()) { Set((uint32_t)slot, boxes[slot]); Tighten(boxes); }
		}
		void Forget() { std::unique_lock<std::shared_mutex> l(lock); valid = false; }

		// the indices below count whose boxes pass
		template<typename T>
		GGObjectList Near(const wi::vector<AABB>& boxes, size_t count, const T& test) const
		{
			GGObjectList r;
			r.count = count;
			if (gg_object_cells == 0) return r;
			{
				std::shared_lock<std::shared_mutex> l(lock);
				if (!valid) return r;
				r.all = false;
				const size_t looked = Walk(boxes, count, test, r.list, true, count / 4);
				if (looked == wide)
				{
					r.all = true;
					r.list.clear();
					gg_cells_wide.fetch_add(1, std::memory_order_relaxed);
					return r;
				}
				gg_cells_boxes.fetch_add(looked, std::memory_order_relaxed);
			}
			std::sort(r.list.begin(), r.list.end());
			gg_cells_calls.fetch_add(1, std::memory_order_relaxed);
			if (gg_object_cells == 2) Check(boxes, count, test, r.list, true);
			return r;
		}
		// every index in a cell whose box passes, not looked at one by one and in no order; false where there are no cells: all of them are to be looked at
		template<typename T>
		bool Around(const wi::vector<AABB>& boxes, size_t count, const T& test, wi::vector<uint32_t>& out) const
		{
			out.clear();
			if (gg_object_cells == 0) return false;
			{
				std::shared_lock<std::shared_mutex> l(lock);
				if (!valid) return false;
				if (Walk(boxes, count, test, out, false, count / 2) == wide)
				{
					out.clear();
					gg_cells_wide.fetch_add(1, std::memory_order_relaxed);
					return false;
				}
			}
			gg_cells_calls.fetch_add(1, std::memory_order_relaxed);
			if (gg_object_cells == 2)
			{
				wi::vector<uint32_t> sorted = out;
				std::sort(sorted.begin(), sorted.end());
				Check(boxes, count, test, sorted, false);
			}
			return true;
		}

	private:
		void Reset()
		{
			cells.clear(); blocks.clear(); cell_of.clear(); place_of.clear(); dirty_cells.clear(); dirty_blocks.clear(); cell_at.clear(); block_at.clear();
			valid = false;
		}
		static uint64_t Key(int x, int z) { return ((uint64_t)(uint32_t)x << 32) | (uint32_t)z; }
		uint32_t CellFor(const AABB& b)
		{
			const float w = b._max.x - b._min.x, d = b._max.z - b._min.z, h = b._max.y - b._min.y;
			const float x = (b._min.x + b._max.x) * 0.5f, z = (b._min.z + b._max.z) * 0.5f;
			if (!(w >= 0 && d >= 0 && h >= 0 && w <= cell_size * 2 && d <= cell_size * 2 && std::fabs(x) < 400000.0f && std::fabs(z) < 400000.0f)) return 0; // a NaN too
			const int cx = (int)std::floor(x / cell_size), cz = (int)std::floor(z / cell_size);
			auto it = cell_at.find(Key(cx, cz));
			if (it != cell_at.end()) return it->second;
			const uint64_t bk = Key(cx >> 3, cz >> 3);
			auto bt = block_at.find(bk);
			uint32_t block;
			if (bt == block_at.end()) { block = (uint32_t)blocks.size(); blocks.emplace_back(); block_at[bk] = block; }
			else block = bt->second;
			const uint32_t c = (uint32_t)cells.size();
			cells.emplace_back();
			cells[c].block = block;
			blocks[block].cells.push_back(c);
			cell_at[Key(cx, cz)] = c;
			return c;
		}
		void Dirty(uint32_t c)
		{
			if (c == 0 || cells[c].dirty) return;
			cells[c].dirty = true;
			dirty_cells.push_back(c);
		}
		void Out(uint32_t i)
		{
			Cell& c = cells[cell_of[i]];
			const uint32_t p = place_of[i], last = c.objects.back();
			c.objects[p] = last;
			place_of[last] = p;
			c.objects.pop_back();
			Dirty(cell_of[i]);
		}
		void In(uint32_t i, uint32_t c)
		{
			cell_of[i] = c;
			place_of[i] = (uint32_t)cells[c].objects.size();
			cells[c].objects.push_back(i);
			Dirty(c);
		}
		void Set(uint32_t i, const AABB& b)
		{
			const uint32_t c = CellFor(b);
			if (c == cell_of[i]) { Dirty(c); return; }
			Out(i);
			In(i, c);
		}
		void Push(const AABB& b)
		{
			const uint32_t c = CellFor(b), i = (uint32_t)cell_of.size();
			cell_of.push_back(0);
			place_of.push_back(0);
			In(i, c);
		}
		void Pop()
		{
			Out((uint32_t)cell_of.size() - 1);
			cell_of.pop_back();
			place_of.pop_back();
		}
		static void Hold(AABB& a, const AABB& b)
		{
			a._min.x = std::min(a._min.x, b._min.x); a._min.y = std::min(a._min.y, b._min.y); a._min.z = std::min(a._min.z, b._min.z);
			a._max.x = std::max(a._max.x, b._max.x); a._max.y = std::max(a._max.y, b._max.y); a._max.z = std::max(a._max.z, b._max.z);
		}
		void Tighten(const wi::vector<AABB>& boxes)
		{
			for (uint32_t c : dirty_cells)
			{
				Cell& cell = cells[c];
				cell.dirty = false;
				AABB box;
				for (uint32_t i : cell.objects) if (i < boxes.size()) Hold(box, boxes[i]);
				if (!cell.objects.empty())
				{
					// a unit more all round: a test's own rounding this far from the origin
					box._min.x -= 1; box._min.y -= 1; box._min.z -= 1; box._max.x += 1; box._max.y += 1; box._max.z += 1;
				}
				cell.box = box;
				if (!blocks[cell.block].dirty) { blocks[cell.block].dirty = true; dirty_blocks.push_back(cell.block); }
			}
			dirty_cells.clear();
			for (uint32_t b : dirty_blocks)
			{
				Block& block = blocks[b];
				block.dirty = false;
				AABB box;
				for (uint32_t c : block.cells) if (!cells[c].objects.empty()) Hold(box, cells[c].box);
				block.box = box;
			}
			dirty_blocks.clear();
		}
		template<typename T>
		size_t Walk(const wi::vector<AABB>& boxes, size_t count, const T& test, wi::vector<uint32_t>& out, bool each, size_t most) const
		{
			size_t looked = 0;
			auto take = [&](uint32_t i) {
				if (i >= count) return;
				looked++;
				if (!each || test(boxes[i])) out.push_back(i);
			};
			if (!cells.empty()) for (uint32_t i : cells[0].objects) take(i);
			for (const Block& block : blocks)
			{
				if (!(block.box._min.x <= block.box._max.x) || !test(block.box)) continue;
				for (uint32_t c : block.cells)
				{
					const Cell& cell = cells[c];
					if (cell.objects.empty() || !test(cell.box)) continue;
					if (looked + cell.objects.size() > most) return wide;
					for (uint32_t i : cell.objects) take(i);
				}
			}
			for (size_t i = cell_of.size(); i < count; ++i) take((uint32_t)i); // newer than the last update
			return looked;
		}
		template<typename T>
		void Check(const wi::vector<AABB>& boxes, size_t count, const T& test, const wi::vector<uint32_t>& got, bool each) const
		{
			size_t g = 0;
			unsigned long long missed = 0, extra = 0;
			for (size_t i = 0; i < count; ++i)
			{
				while (g < got.size() && got[g] < i) { g++; if (each) extra++; }
				const bool in = g < got.size() && got[g] == i;
				if (in) g++;
				const bool want = test(boxes[i]);
				if (want && !in) missed++;
				if (!want && in && each) extra++;
			}
			gg_cells_checked.fetch_add(1, std::memory_order_relaxed);
			gg_cells_missed.fetch_add(missed, std::memory_order_relaxed);
			gg_cells_extra.fetch_add(extra, std::memory_order_relaxed);
		}
	};
}
