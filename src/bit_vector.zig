const std = @import("std");

const Mapper = @import("mapper.zig").Mapper;
const Writer = @import("mapper.zig").Writer;
const Reader = @import("mapper.zig").Reader;
const RankIndex = @import("rank_index.zig").RankIndex;

pub const BitVector = struct {
    const Unit = u64;
    const WordSize = @bitSizeOf(Unit);

    size: usize = 0,
    num_1s: usize = 0,
    units: std.ArrayList(Unit),
    ranks: std.ArrayList(RankIndex),
    select0s: std.ArrayList(u32),
    select1s: std.ArrayList(u32),

    pub const empty: BitVector = .{
        .units = .empty,
        .ranks = .empty,
        .select0s = .empty,
        .select1s = .empty,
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

        bv.ranks = mapper.mapArrayList(RankIndex);
        bv.select0s = mapper.mapArrayList(u32);
        bv.select1s = mapper.mapArrayList(u32);

        return bv;
    }

    pub fn read(gpa: std.mem.Allocator, reader: *Reader) !BitVector {
        var bv: BitVector = .empty;
        bv.units = try reader.readArrayList(gpa, Unit);
        bv.size = try reader.read(u32);
        bv.num_1s = try reader.read(u32);
        bv.ranks = try reader.readArrayList(gpa, RankIndex);
        bv.select0s = try reader.readArrayList(gpa, u32);
        bv.select1s = try reader.readArrayList(gpa, u32);

        return bv;
    }

    pub fn write(self: *BitVector, writer: *Writer) !void {
        try writer.writeArrayList(Unit, self.units);
        try writer.writeInt(u32, @intCast(self.size));
        try writer.writeInt(u32, @intCast(self.num_1s));
        try writer.writeArrayList(RankIndex, self.ranks);
        try writer.writeArrayList(u32, self.select0s);
        try writer.writeArrayList(u32, self.select1s);
    }

    pub fn get(self: *const BitVector, i: usize) u1 {
        std.debug.assert(i < self.size);

        return @intFromBool(self.units.items[i / WordSize] & @as(Unit, 1) << @intCast(i % WordSize) != 0);
    }

    pub fn build(self: *BitVector, allocator: std.mem.Allocator, enables_select0: bool, enables_select1: bool) !void {
        var temp: BitVector = .empty;
        try temp.build_index(self, allocator, enables_select0, enables_select1);

        try self.units.shrinkToLen(allocator);
        std.mem.swap(std.ArrayList(Unit), &self.units, &temp.units);
        std.mem.swap(BitVector, self, &temp);
    }

    fn build_index(self: *BitVector, bv: *BitVector, allocator: std.mem.Allocator, enables_select0: bool, enables_select1: bool) !void {
        const num_bits = bv.size;

        const old_ranks_len = self.ranks.items.len;
        try self.ranks.resize(allocator, (num_bits / 512) + @intFromBool((num_bits % 512) != 0) + 1);
        @memset(self.ranks.items[old_ranks_len..], .{ .rel_hi = 0, .rel_lo = 0 });

        var num_0s: usize = 0;
        var num_1s: usize = 0;

        const num_units = bv.units.items.len;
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

                const unit = bv.units.items[unit_id];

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
                        try self.select0s.append(allocator, @intCast(select_bit(zero_bit_id, bit_id, ~unit)));
                    }
                    num_0s += unit_num_0s;
                }
                if (enables_select1) {
                    // wrapping subtraction
                    const one_bit_id = (0 -% num_1s) % 512;
                    if (unit_num_1s > one_bit_id) {
                        try self.select1s.append(allocator, @intCast(select_bit(one_bit_id, bit_id, unit)));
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
        self.num_1s = bv.num_1s;
        self.ranks.lastPtr().?.abs = @intCast(num_1s);

        if (enables_select0) {
            try self.select0s.append(allocator, @intCast(num_bits));
            try self.select0s.shrinkToLen(allocator);
        }
        if (enables_select1) {
            try self.select1s.append(allocator, @intCast(num_bits));
            try self.select1s.shrinkToLen(allocator);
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

    pub fn rank1(self: *const BitVector, i: usize) usize {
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

    pub fn select1(self: *const BitVector, i_: usize) usize {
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

    pub fn select0(self: *const BitVector, i_: usize) usize {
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

    pub fn deinit(self: *BitVector, allocator: std.mem.Allocator) void {
        self.units.deinit(allocator);
        self.ranks.deinit(allocator);
        self.select0s.deinit(allocator);
        self.select1s.deinit(allocator);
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
    try std.testing.expectEqual(actual.len, bv.size);
    for (0..bv.size) |i| {
        try std.testing.expectEqual(actual[i], bv.get(i));

        try std.testing.expectEqual(total_num1s, bv.rank1(i));

        // [1 0 1 0 1 1 0 1]

        if (actual[i] == 1) total_num1s += 1;
    }
    try std.testing.expectEqual(total_num1s, bv.num_1s);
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
