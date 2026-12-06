const std = @import("std");

const Mapper = @import("mapper.zig").Mapper;
const Writer = @import("mapper.zig").Writer;
const Reader = @import("mapper.zig").Reader;
const RankIndex = @import("rank_index.zig").RankIndex;
const FlatVector = @import("flat_vector.zig").FlatVector;

pub const BitVector = struct {
    const Unit = u64;
    const WordSize = @bitSizeOf(Unit);

    size: usize = 0,
    num_1s: usize = 0,
    units: std.ArrayList(Unit),
    ranks: std.ArrayList(RankIndex),
    select0s: std.ArrayList(u32),
    select1s: std.ArrayList(u32),

    new_ranks: Rank,

    pub const empty: BitVector = .{
        .units = .empty,
        .ranks = .empty,
        .select0s = .empty,
        .select1s = .empty,
        .new_ranks = .empty,
    };

    pub fn append(self: *BitVector, allocator: std.mem.Allocator, bit: u1) !void {
        std.debug.assert(self.size != std.math.maxInt(u32));

        if (self.size == @bitSizeOf(Unit) * self.units.items.len) {
            const old_len = self.units.items.len;
            try self.units.resize(allocator, self.units.items.len + (64 / WordSize));
            @memset(self.units.items[old_len..], 0);
        }

        if (bit == 1) {
            self.units.items[self.size / WordSize] |= (@as(Unit, 1) << @intCast(self.size % WordSize));
            self.num_1s += 1;
        }
        self.size += 1;
    }

    pub fn map(mapper: *Mapper) BitVector {
        var bv: BitVector = .empty;
        bv.units = mapper.mapArrayList(Unit);

        bv.size = mapper.map(u32);
        bv.num_1s = mapper.map(u32);
        std.debug.assert(bv.num_1s <= bv.size);

        bv.new_ranks = Rank.map(mapper, bv.units.items);

        return bv;
    }

    pub fn read(gpa: std.mem.Allocator, reader: *Reader) !BitVector {
        var bv: BitVector = .empty;
        bv.units = .fromOwnedSlice(try reader.readSlice(gpa, Unit));
        bv.size = try reader.read(u32);
        bv.num_1s = try reader.read(u32);
        bv.new_ranks = try Rank.read(gpa, reader, bv.units.items);

        return bv;
    }

    pub fn write(self: *BitVector, writer: *Writer) !void {
        try writer.writeSlice(Unit, self.units.items);
        try writer.writeInt(u32, @intCast(self.size));
        try writer.writeInt(u32, @intCast(self.num_1s));
        try self.new_ranks.write(writer);
    }

    pub fn get(self: *const BitVector, i: usize) u1 {
        std.debug.assert(i < self.size);

        return @intFromBool(self.units.items[i / WordSize] & @as(Unit, 1) << @intCast(i % WordSize) != 0);
    }

    pub fn build(self: *BitVector, gpa: std.mem.Allocator, enables_select0: bool, enables_select1: bool) !void {
        self.new_ranks = try .build(gpa, self.units.items, enables_select1);

        const num_bits = self.size;

        const capacity = (num_bits / 512) + @intFromBool((num_bits % 512) != 0) + 1;
        self.ranks = try .initCapacity(gpa, capacity);
        self.ranks.items.len = capacity;

        var num_0s: usize = 0;
        var num_1s: usize = 0;

        const num_units = self.units.items.len;
        for (0..num_units) |unit_id| {
            const bit_id = unit_id * WordSize;

            if ((bit_id % 64) == 0) {
                const rank_id = bit_id / 512;

                switch ((bit_id / 64) % 8) {
                    0 => {
                        self.ranks.items[rank_id].abs = @intCast(num_1s);
                    },
                    1 => {
                        self.ranks.items[rank_id].set_rel1(@intCast(num_1s - self.ranks.items[rank_id].abs));
                    },
                    2 => {
                        self.ranks.items[rank_id].set_rel2(@intCast(num_1s - self.ranks.items[rank_id].abs));
                    },
                    3 => {
                        self.ranks.items[rank_id].set_rel3(@intCast(num_1s - self.ranks.items[rank_id].abs));
                    },
                    4 => {
                        self.ranks.items[rank_id].set_rel4(@intCast(num_1s - self.ranks.items[rank_id].abs));
                    },
                    5 => {
                        self.ranks.items[rank_id].set_rel5(@intCast(num_1s - self.ranks.items[rank_id].abs));
                    },
                    6 => {
                        self.ranks.items[rank_id].set_rel6(@intCast(num_1s - self.ranks.items[rank_id].abs));
                    },
                    7 => {
                        self.ranks.items[rank_id].set_rel7(@intCast(num_1s - self.ranks.items[rank_id].abs));
                    },
                    else => unreachable,
                }

                const unit = self.units.items[unit_id];

                // push_back resizes with 0, so the high bits of the last unit are 0 and
                // do not affect the 1s count.
                const unit_num_1s = @popCount(unit);

                if (enables_select0) {
                    // num_0s is somewhat move involved to compute, so only do it if we
                    // need it.  The last word has zeros in the high bits, so that needs
                    // to be accounted for when computing the unit_num_0s from unit_num_1s.
                    const bits_remaining = num_bits - bit_id;
                    const unit_num_0s =
                        @min(bits_remaining, WordSize) - unit_num_1s;

                    // wrapping subtraction
                    const zero_bit_id = (0 -% num_0s) % 512;
                    if (unit_num_0s > zero_bit_id) {
                        // select0s_ is uint32_t, but select_bit returns size_t, so cast to
                        // suppress narrowing conversion warning.  push_back checks the
                        // size, so there is no truncation here.
                        try self.select0s.append(gpa, @intCast(select_bit(zero_bit_id, bit_id, ~unit)));
                    }
                    num_0s += unit_num_0s;
                }
                if (enables_select1) {
                    // wrapping subtraction
                    const one_bit_id = (0 -% num_1s) % 512;
                    if (unit_num_1s > one_bit_id) {
                        try self.select1s.append(gpa, @intCast(select_bit(one_bit_id, bit_id, unit)));
                    }
                }
                num_1s += unit_num_1s;
            }
        }

        if ((num_bits % 512) != 0) {
            const rank_id = (num_bits - 1) / 512;

            sw: switch (((num_bits - 1) / 64) % 8) {
                0 => {
                    self.ranks.items[rank_id].set_rel1(@intCast(num_1s - self.ranks.items[rank_id].abs));
                    continue :sw 1;
                },
                1 => {
                    self.ranks.items[rank_id].set_rel2(@intCast(num_1s - self.ranks.items[rank_id].abs));
                    continue :sw 2;
                },
                2 => {
                    self.ranks.items[rank_id].set_rel3(@intCast(num_1s - self.ranks.items[rank_id].abs));
                    continue :sw 3;
                },
                3 => {
                    self.ranks.items[rank_id].set_rel4(@intCast(num_1s - self.ranks.items[rank_id].abs));
                    continue :sw 4;
                },
                4 => {
                    self.ranks.items[rank_id].set_rel5(@intCast(num_1s - self.ranks.items[rank_id].abs));
                    continue :sw 5;
                },
                5 => {
                    self.ranks.items[rank_id].set_rel6(@intCast(num_1s - self.ranks.items[rank_id].abs));
                    continue :sw 6;
                },
                6 => {
                    self.ranks.items[rank_id].set_rel7(@intCast(num_1s - self.ranks.items[rank_id].abs));
                },
                else => {},
            }
        }

        self.size = num_bits;
        self.num_1s = self.num_1s;
        self.ranks.lastPtr().?.abs = @intCast(num_1s);

        if (enables_select0) {
            try self.select0s.append(gpa, @intCast(num_bits));
            try self.select0s.shrinkToLen(gpa);
        }
        if (enables_select1) {
            try self.select1s.append(gpa, @intCast(num_bits));
            try self.select1s.shrinkToLen(gpa);
        }
    }

    fn select_bit(i_in: usize, bit_id: usize, unit_in: u64) usize {
        std.debug.assert(i_in < @popCount(unit_in));

        var i = i_in;
        var unit = unit_in;
        var pos = bit_id;

        const c32 = @popCount(@as(u32, @truncate(unit)));
        if (i >= c32) {
            i -= c32;
            unit >>= 32;
            pos += 32;
        }

        const c16 = @popCount(@as(u16, @truncate(unit)));
        if (i >= c16) {
            i -= c16;
            unit >>= 16;
            pos += 16;
        }

        const c8 = @popCount(@as(u8, @truncate(unit)));
        if (i >= c8) {
            i -= c8;
            unit >>= 8;
            pos += 8;
        }

        const c4 = @popCount(@as(u4, @truncate(unit)));
        if (i >= c4) {
            i -= c4;
            unit >>= 4;
            pos += 4;
        }

        const c2 = @popCount(@as(u2, @truncate(unit)));
        if (i >= c2) {
            i -= c2;
            unit >>= 2;
            pos += 2;
        }

        const c1 = @as(u1, @truncate(unit));
        if (i >= c1) {
            pos += 1;
        }

        return pos;
    }

    pub fn rank1_old(self: *const BitVector, i: usize) usize {
        std.debug.assert(self.ranks.items.len > 0);
        std.debug.assert(i <= self.size);

        const rank = &self.ranks.items[i / 512];
        var offset = rank.abs;

        offset += switch ((i / 64) % 8) {
            0 => 0,
            1 => @as(u32, @intCast(rank.rel1())),
            2 => @as(u32, @intCast(rank.rel2())),
            3 => @as(u32, @intCast(rank.rel3())),
            4 => @as(u32, @intCast(rank.rel4())),
            5 => @as(u32, @intCast(rank.rel5())),
            6 => @as(u32, @intCast(rank.rel6())),
            7 => @as(u32, @intCast(rank.rel7())),
            else => unreachable,
        };
        if ((i % 64) != 0) {
            offset += @popCount(self.units.items[i / 64] & ((@as(Unit, 1) << @intCast(i % 64)) - 1));
        }
        return offset;
    }

    pub fn rank1(self: *const BitVector, i: usize) usize {
        return self.new_ranks.rank1(i);
    }

    pub fn select1(self: *const BitVector, i: usize) usize {
        return self.new_ranks.select1(i);
    }

    pub fn select1_old(self: *const BitVector, i_: usize) usize {
        var i = i_;
        std.debug.assert(self.select1s.items.len > 0);
        std.debug.assert(i < self.num_1s);

        const select_id = i / 512;
        std.debug.assert((select_id + 1) < self.select1s.items.len);
        if ((i % 512) == 0) {
            return self.select1s.items[select_id];
        }

        var begin = self.select1s.items[select_id] / 512;
        var end = (self.select1s.items[select_id + 1] + 511) / 512;
        if (begin + 10 >= end) {
            while (i >= self.ranks.items[begin + 1].abs) {
                begin += 1;
            }
        } else {
            while (begin + 1 < end) {
                const middle = (begin + end) / 2;
                if (i < self.ranks.items[middle].abs) {
                    end = middle;
                } else {
                    begin = middle;
                }
            }
        }
        const rank_id = begin;
        i -= self.ranks.items[rank_id].abs;

        const rank = &self.ranks.items[rank_id];
        var unit_id = rank_id * 8;
        if (i < rank.rel4()) {
            if (i < rank.rel2()) {
                if (i >= rank.rel1()) {
                    unit_id += 1;
                    i -= rank.rel1();
                }
            } else if (i < rank.rel3()) {
                unit_id += 2;
                i -= rank.rel2();
            } else {
                unit_id += 3;
                i -= rank.rel3();
            }
        } else if (i < rank.rel6()) {
            if (i < rank.rel5()) {
                unit_id += 4;
                i -= rank.rel4();
            } else {
                unit_id += 5;
                i -= rank.rel5();
            }
        } else if (i < rank.rel7()) {
            unit_id += 6;
            i -= rank.rel6();
        } else {
            unit_id += 7;
            i -= rank.rel7();
        }

        return select_bit(i, unit_id * 64, self.units.items[unit_id]);
    }

    pub fn select0(self: *const BitVector, i: usize) usize {
        return self.new_ranks.select0(i);
    }

    pub fn select0_old(self: *const BitVector, i_: usize) usize {
        var i = i_;
        std.debug.assert(self.select0s.items.len > 0);
        std.debug.assert(i < (self.size - self.num_1s));

        const select_id = i / 512;
        std.debug.assert((select_id + 1) < self.select0s.items.len);
        if ((i % 512) == 0) {
            return self.select0s.items[select_id];
        }
        var begin = self.select0s.items[select_id] / 512;
        var end = (self.select0s.items[select_id + 1] + 511) / 512;
        if (begin + 10 >= end) {
            while (i >= ((begin + 1) * 512) - self.ranks.items[begin + 1].abs) {
                begin += 1;
            }
        } else {
            while (begin + 1 < end) {
                const middle = (begin + end) / 2;
                if (i < (middle * 512) - self.ranks.items[middle].abs) {
                    end = middle;
                } else {
                    begin = middle;
                }
            }
        }
        const rank_id = begin;
        i -= (rank_id * 512) - self.ranks.items[rank_id].abs;

        const rank = &self.ranks.items[rank_id];
        var unit_id = rank_id * 8;
        if (i < 256 - rank.rel4()) {
            if (i < 128 - rank.rel2()) {
                if (i >= 64 - rank.rel1()) {
                    unit_id += 1;
                    i -= 64 - rank.rel1();
                }
            } else if (i < 192 - rank.rel3()) {
                unit_id += 2;
                i -= 128 - rank.rel2();
            } else {
                unit_id += 3;
                i -= 192 - rank.rel3();
            }
        } else if (i < 384 - rank.rel6()) {
            if (i < 320 - rank.rel5()) {
                unit_id += 4;
                i -= 256 - rank.rel4();
            } else {
                unit_id += 5;
                i -= 320 - rank.rel5();
            }
        } else if (i < 448 - rank.rel7()) {
            unit_id += 6;
            i -= 384 - rank.rel6();
        } else {
            unit_id += 7;
            i -= 448 - rank.rel7();
        }

        return select_bit(i, unit_id * 64, ~self.units.items[unit_id]);
    }

    pub fn ioSize(self: *const BitVector) usize {
        const units_size = self.units.items.len * @sizeOf(Unit);
        const ranks_size = self.ranks.items.len * @sizeOf(RankIndex);
        const selects_size = (self.select0s.items.len + self.select1s.items.len) * @sizeOf(u32);
        return units_size + ranks_size + selects_size;
    }

    pub fn deinit(self: *BitVector, gpa: std.mem.Allocator) void {
        self.units.deinit(gpa);
        self.ranks.deinit(gpa);
        self.select0s.deinit(gpa);
        self.select1s.deinit(gpa);
        self.new_ranks.deinit(gpa);
    }
};

// CS-poppy, as in https://arxiv.org/html/2206.01149v2#bib.bib19
// A rank block is 2048 bytes, each sub-block is 8 bytes -> maximum of 8 popcounts per rank query
// Around 3.51 % of additional overhead over just storing the bitvector.
// This is a lot more compact than the original structure used by c++ marisa which had around 16% overhead.
const RankBlock = packed struct(u64) {
    abs: u32 = 0, // Total number of set before this block
    c0: u10 = 0, // Number of bits in sub-block 0, 0-511
    c1: u10 = 0, // Number of bits in sub-block 1, 512-1023
    c2: u10 = 0, // Number of bits in sub-block 2, 1024-1535
    // (don't need to store c3 as there are no blocks after it)
    _pad: u2 = 0,
};

const Rank = struct {
    const Unit = u64;

    ranks: []const RankBlock,
    // Stores the block index of the every 8192:th 1-bit
    select1s: []const u32,
    units: []const Unit,

    pub const empty: Rank = .{ .ranks = &.{}, .units = &.{}, .select1s = &.{} };

    fn build(gpa: std.mem.Allocator, units: []const Unit, enable_select1: bool) !Rank {
        var ranks: std.ArrayList(RankBlock) = .empty;

        var select1s: std.ArrayList(u32) = .empty;
        if (enable_select1) try select1s.append(gpa, 0);

        var num_1s: u32 = 0;
        var rank: RankBlock = .{};

        for (units, 0..) |unit, i| {
            num_1s += @popCount(unit);

            const next = i + 1;
            if (next % 32 == 0) {
                // If the next unit is in a different block, write this block
                try ranks.append(gpa, rank);
                rank = .{ .abs = num_1s };

                if (enable_select1 and num_1s > 8192 * select1s.items.len) {
                    try select1s.append(gpa, @intCast(i / 32));
                }
            } else if (next % 8 == 0) {
                // else if the next unit is in a different sub-block, write the current sub block
                switch ((next % 32) / 8) {
                    1 => rank.c0 = @intCast(num_1s - rank.abs),
                    2 => rank.c1 = @intCast(num_1s - rank.c0 - rank.abs),
                    3 => rank.c2 = @intCast(num_1s - rank.c1 - rank.c0 - rank.abs),
                    else => unreachable,
                }
            }
        }
        // Append any leftover rank
        if (units.len % 32 != 0) {
            switch ((units.len % 32) / 8) {
                0 => rank.c0 = @intCast(num_1s - rank.abs),
                1 => rank.c1 = @intCast(num_1s - rank.c0 - rank.abs),
                2 => rank.c2 = @intCast(num_1s - rank.c1 - rank.c0 - rank.abs),
                3 => {},
                else => unreachable,
            }
            try ranks.append(gpa, rank);
        }
        try ranks.append(gpa, .{ .abs = num_1s });

        if (enable_select1) {
            if (num_1s > 8192 * select1s.items.len) {
                try select1s.append(gpa, @intCast(ranks.items.len - 2));
            }
            try select1s.append(gpa, @intCast(ranks.items.len - 1));
        }

        return .{
            .ranks = try ranks.toOwnedSlice(gpa),
            .units = units,
            .select1s = try select1s.toOwnedSlice(gpa),
        };
    }

    fn map(mapper: *Mapper, units: []const Unit) Rank {
        var rank: Rank = .empty;
        rank.ranks = mapper.mapSlice(RankBlock);
        rank.units = units;
        rank.select1s = mapper.mapSlice(u32);
        return rank;
    }

    pub fn write(self: *Rank, writer: *Writer) !void {
        try writer.writeSlice(RankBlock, self.ranks);
        try writer.writeSlice(u32, self.select1s);
    }

    pub fn read(gpa: std.mem.Allocator, reader: *Reader, units: []const Unit) !Rank {
        var rank: Rank = .empty;
        rank.units = units;
        rank.ranks = try reader.readSlice(gpa, RankBlock);
        rank.select1s = try reader.readSlice(gpa, u32);
        return rank;
    }

    fn rank1(self: *const Rank, i: usize) usize {
        const block = self.ranks[i / 2048];
        var rank: usize = block.abs;

        switch ((i / 512) % 4) {
            0 => {},
            1 => rank += block.c0,
            2 => rank += @as(usize, block.c0) + block.c1,
            3 => rank += @as(usize, block.c0) + block.c1 + block.c2,
            else => unreachable,
        }

        const sub_block_start = (i / 512) * 8;
        const target_word = i / 64;

        for (self.units[sub_block_start..target_word]) |w| {
            rank += @popCount(w);
        }

        if (i % 64 != 0) {
            const mask = (@as(Unit, 1) << @truncate(i % 64)) - 1;
            rank += @popCount(self.units[target_word] & mask);
        }
        return rank;
    }

    fn select1(self: *const Rank, i: usize) usize {
        var begin = self.select1s[i / 8192];
        var end = @min(self.select1s[i / 8192 + 1] + 1, self.ranks.len - 1);

        if (end - begin <= 10) {
            while (i >= self.ranks[begin + 1].abs) begin += 1;
        } else {
            while (begin + 1 < end) {
                const middle = (begin + end) / 2;
                if (i < self.ranks[middle].abs) {
                    end = middle;
                } else {
                    begin = middle;
                }
            }
        }
        const block_id = begin;
        const block = self.ranks[block_id];
        var rem = i - self.ranks[block_id].abs;
        var sub: usize = 0;
        if (rem >= block.c0) {
            rem -= block.c0;
            sub = 1;
            if (rem >= block.c1) {
                rem -= block.c1;
                sub = 2;
                if (rem >= block.c2) {
                    rem -= block.c2;
                    sub = 3;
                }
            }
        }
        var word_id = block_id * 32 + sub * 8;
        while (true) {
            const cnt = @popCount(self.units[word_id]);
            if (rem < cnt) break;
            rem -= cnt;
            word_id += 1;
        }
        return word_id * 64 + select_bit(rem, self.units[word_id]);
    }

    fn select0(self: *const Rank, i: usize) usize {
        var begin: usize = 0;
        var end = self.ranks.len - 1;

        while (begin + 1 < end) {
            const middle = (begin + end) / 2;
            const zeros_before = (middle * 2048) - self.ranks[middle].abs;
            if (i < zeros_before) {
                end = middle;
            } else {
                begin = middle;
            }
        }
        const block_id = begin;
        const block = self.ranks[block_id];
        var rem = i - ((block_id * 2048) - self.ranks[block_id].abs);
        var sub: usize = 0;
        if (rem >= 512 - block.c0) {
            rem -= 512 - block.c0;
            sub = 1;
            if (rem >= 512 - block.c1) {
                rem -= 512 - block.c1;
                sub = 2;
                if (rem >= 512 - block.c2) {
                    rem -= 512 - block.c2;
                    sub = 3;
                }
            }
        }
        var word_id = block_id * 32 + sub * 8;
        while (true) {
            const cnt = 64 - @popCount(self.units[word_id]);
            if (rem < cnt) break;
            rem -= cnt;
            word_id += 1;
        }
        return word_id * 64 + select_bit(rem, ~self.units[word_id]);
    }

    /// Run 'select1' on a single 64-bit word.
    fn select_bit(i_in: usize, unit: u64) usize {
        const bytes: @Vector(8, u8) = @bitCast(unit);
        const counts: [8]u8 = @popCount(bytes);

        var rem = i_in;
        var byte_idx: usize = 0;
        while (rem >= counts[byte_idx]) : (byte_idx += 1) {
            rem -= counts[byte_idx];
        }

        // Clear the lowest `rem` set bits in that byte, then @ctz:
        var b: u8 = @as([8]u8, bytes)[byte_idx];
        for (0..rem) |_| b &= b - 1;
        return byte_idx * 8 + @ctz(b);
    }

    fn deinit(self: *Rank, gpa: std.mem.Allocator) void {
        gpa.free(self.ranks);
        gpa.free(self.select1s);
    }
};

fn newBitVector(gpa: std.mem.Allocator, size: usize) !struct { BitVector, []u1 } {
    var bv: BitVector = .empty;

    var actual: std.ArrayList(u1) = .empty;

    var rand = std.Random.DefaultPrng.init(std.testing.random_seed);
    var random = rand.random();

    for (0..size) |_| {
        const b = random.int(u1);
        try bv.append(gpa, b);
        try actual.append(gpa, b);
    }

    return .{ bv, try actual.toOwnedSlice(gpa) };
}

fn testBitVector(bv: *const BitVector, actual: []u1) !void {
    var total_num1s: usize = 0;
    var total_num0s: usize = 0;
    try std.testing.expectEqual(actual.len, bv.size);

    for (0..bv.size) |i| {
        try std.testing.expectEqual(actual[i], bv.get(i));
        try std.testing.expectEqual(total_num1s, bv.rank1(i));

        if (actual[i] == 1) {
            try std.testing.expectEqual(i, bv.select1(total_num1s));
            total_num1s += 1;
        } else {
            try std.testing.expectEqual(i, bv.select0(total_num0s));
            total_num0s += 1;
        }
    }
    try std.testing.expectEqual(total_num1s, bv.num_1s);
    try std.testing.expectEqual(total_num1s, bv.rank1(bv.size));
}

test "BitVector" {
    const gpa = std.testing.allocator;

    var bv, const actual = try newBitVector(gpa, 1024);
    defer bv.deinit(gpa);
    defer gpa.free(actual);

    try bv.build(gpa, true, true);

    try testBitVector(&bv, actual);
}

test "BitVector write & map" {
    const gpa = std.testing.allocator;

    var bv, const actual = try newBitVector(gpa, 1024 * 1024);
    defer bv.deinit(gpa);
    defer gpa.free(actual);

    try bv.build(gpa, true, true);

    var allocating_w = std.Io.Writer.Allocating.init(gpa);
    defer allocating_w.deinit();

    var writer = Writer.init(&allocating_w.writer);

    try bv.write(&writer);

    var mapper = Mapper.init(allocating_w.written());
    const mapped = BitVector.map(&mapper);

    try testBitVector(&mapped, actual);
}

test "BitVector write & read" {
    const gpa = std.testing.allocator;

    var bv, const actual = try newBitVector(gpa, 1024 * 1024);
    defer bv.deinit(gpa);
    defer gpa.free(actual);

    try bv.build(gpa, true, true);

    var allocating_w = std.Io.Writer.Allocating.init(gpa);
    defer allocating_w.deinit();

    var writer = Writer.init(&allocating_w.writer);

    try bv.write(&writer);

    var io_reader: std.Io.Reader = .fixed(allocating_w.written());
    var marisa_reader: Reader = .init(&io_reader);

    var read = try BitVector.read(gpa, &marisa_reader);
    defer read.deinit(gpa);

    try testBitVector(&read, actual);
}
