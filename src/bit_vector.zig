const std = @import("std");

const Mapper = @import("mapper.zig").Mapper;

pub const BitVector = struct {
    const Unit = u64;
    const WordSize = @bitSizeOf(Unit);
    const Self = @This();

    size: usize = 0,
    num_1s: usize = 0,
    units: std.ArrayList(Unit),
    ranks: std.ArrayList(RankIndex),
    select0s: std.ArrayList(u32),
    select1s: std.ArrayList(u32),

    pub const empty: Self = .{
        .units = .empty,
        .ranks = .empty,
        .select0s = .empty,
        .select1s = .empty,
    };

    pub fn append(self: *Self, allocator: std.mem.Allocator, bit: u1) !void {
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

    pub fn map(mapper: *Mapper) void {
        
    }

    pub fn get(self: Self, i: usize) u1 {
        std.debug.assert(i < self.size);

        return @intFromBool(self.units.items[i / WordSize] & (@as(usize, 1) << @intCast(i % WordSize)) != 0);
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

    pub fn rank1(self: *BitVector, i: usize) usize {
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

    pub fn select1(self: *BitVector, i_: usize) usize {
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

    pub fn select0(self: *BitVector, i_: usize) usize {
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

    // fn swap(self: *BitVector, rhs: *BitVector) void {
    //     std.mem.swap(std.ArrayList(Unit), self.units, rhs.units);
    //     std.mem.swap(usize, self.size, rhs.size);
    //     std.mem.swap(usize, self.num_1s, rhs.num_1s);
    //     std.mem.swap(std.ArrayList(RankIndex), self.ranks, rhs.ranks);
    //     std.mem.swap(std.ArrayList(u32), self.select0s, rhs.select0s);
    //     std.mem.swap(std.ArrayList(u32), self.select1s, rhs.select1s);
    // }

    pub fn deinit(self: *BitVector, allocator: std.mem.Allocator) void {
        self.units.deinit(allocator);
        self.ranks.deinit(allocator);
        self.select0s.deinit(allocator);
        self.select1s.deinit(allocator);
    }
};

const RankIndex = struct {
    abs: u32 = 0,
    rel_lo: u32,
    rel_hi: u32,

    fn set_rel1(self: *RankIndex, value: u32) void {
        std.debug.assert(value <= 64);
        self.rel_lo = @intCast((self.rel_lo & ~@as(u32, 0x7F)) | (value & 0x7F));
    }
    fn set_rel2(self: *RankIndex, value: u32) void {
        std.debug.assert(value <= 128);
        self.rel_lo = @intCast((self.rel_lo & ~@as(u32, 0xFF << 7)) |
            ((value & 0xFF) << 7));
    }
    fn set_rel3(self: *RankIndex, value: u32) void {
        std.debug.assert(value <= 192);
        self.rel_lo = @intCast((self.rel_lo & ~@as(u32, 0xFF << 15)) |
            ((value & 0xFF) << 15));
    }
    fn set_rel4(self: *RankIndex, value: u32) void {
        std.debug.assert(value <= 256);
        self.rel_lo = @intCast((self.rel_lo & ~@as(u32, 0x1FF << 23)) |
            ((value & 0x1FF) << 23));
    }
    fn set_rel5(self: *RankIndex, value: u32) void {
        std.debug.assert(value <= 320);
        self.rel_hi = @intCast((self.rel_hi & ~@as(u32, 0x1FF)) | (value & 0x1FF));
    }
    fn set_rel6(self: *RankIndex, value: u32) void {
        std.debug.assert(value <= 384);
        self.rel_hi = @intCast((self.rel_hi & ~@as(u32, 0x1FF << 9)) |
            ((value & 0x1FF) << 9));
    }
    fn set_rel7(self: *RankIndex, value: u32) void {
        std.debug.assert(value <= 448);
        self.rel_hi = @intCast((self.rel_hi & ~@as(u32, 0x1FF << 18)) |
            ((value & 0x1FF) << 18));
    }

    fn rel1(self: *RankIndex) usize {
        return self.rel_lo & 0x7F;
    }
    fn rel2(self: *RankIndex) usize {
        return (self.rel_lo >> 7) & 0xFF;
    }
    fn rel3(self: *RankIndex) usize {
        return (self.rel_lo >> 15) & 0xFF;
    }
    fn rel4(self: *RankIndex) usize {
        return (self.rel_lo >> 23) & 0x1FF;
    }
    fn rel5(self: *RankIndex) usize {
        return self.rel_hi & 0x1FF;
    }
    fn rel6(self: *RankIndex) usize {
        return (self.rel_hi >> 9) & 0x1FF;
    }
    fn rel7(self: *RankIndex) usize {
        return (self.rel_hi >> 18) & 0x1FF;
    }
};

test "BitVector" {
    const allocator = std.testing.allocator;
    var bv: BitVector = .empty;
    defer bv.deinit(allocator);

    try bv.append(allocator, 0);
    try std.testing.expectEqual(bv.num_1s, 0);
    try bv.append(allocator, 1);
    try std.testing.expectEqual(bv.num_1s, 1);

    for (0..64) |_| {
        try bv.append(allocator, 1);
    }
    try std.testing.expectEqual(bv.num_1s, 65);
    try std.testing.expectEqual(bv.units.items.len, if (BitVector.WordSize == 64) 2 else 3);
}
