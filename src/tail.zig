const std = @import("std");

const BitVector = @import("bit_vector.zig").BitVector;
const LookupState = @import("agent.zig").LookupState;
const PredictiveSearchAgent = @import("agent.zig").PredictiveSearchAgent;
const Mapper = @import("mapper.zig").Mapper;
const Writer = @import("mapper.zig").Writer;
const Reader = @import("mapper.zig").Reader;

pub const TailMode = enum(u2) {
    text_tail,
    binary_tail,
};

/// Packs all tail strings into a compact byte buffer, merging suffixes
pub const Tail = struct {
    buf: std.ArrayList(u8),
    end_flags: BitVector,

    pub const empty: Tail = .{
        .buf = .empty,
        .end_flags = .empty,
    };

    /// Returns tail and a vector of offsets
    pub fn init(
        gpa: std.mem.Allocator,
        entries: []Entry,
        mode: TailMode,
    ) !struct { tail: Tail, offsets: std.ArrayList(u32) } {
        for (entries, 0..) |*entry, i| {
            entry.id = i;
        }
        std.mem.sort(Entry, entries, {}, Entry.lessThanAlpha);

        var buf: std.ArrayList(u8) = .empty;
        var offsets: std.ArrayList(u32) = .empty;
        try offsets.resize(gpa, entries.len);
        var end_flags: BitVector = .empty;

        var dummy: Entry = .{ .str = "" };
        var last: *const Entry = &dummy;

        var i = entries.len;
        while (i > 0) : (i -= 1) {
            var current = &entries[i - 1];
            std.debug.assert(current.length() != 0);
            var match_: usize = 0;
            while ((match_ < current.length()) and (match_ < last.length()) and (last.get(match_) == current.get(match_))) {
                match_ += 1;
            }

            if ((match_ == current.length()) and (last.length() != 0)) {
                offsets.items[current.id] = @intCast(offsets.items[last.id] + last.length() - match_);
            } else {
                offsets.items[current.id] = @intCast(buf.items.len);
                for (1..current.length() + 1) |j| {
                    try buf.append(gpa, current.get(current.length() - j));
                }
                if (mode == .text_tail) {
                    try buf.append(gpa, 0);
                } else {
                    for (1..current.str.len) |_| {
                        try end_flags.append(gpa, 0);
                    }
                    try end_flags.append(gpa, 1);
                }

                if (buf.items.len > std.math.maxInt(u32)) return error.TooLarge;
            }
            last = current;
        }
        try buf.shrinkToLen(gpa);

        return .{ .tail = .{ .buf = buf, .end_flags = end_flags }, .offsets = offsets };
    }

    pub fn map(mapper: *Mapper) Tail {
        const buf = mapper.mapArrayList(u8);
        const end_flags = BitVector.map(mapper);
        return .{ .buf = buf, .end_flags = end_flags };
    }

    pub fn read(gpa: std.mem.Allocator, reader: *Reader) !Tail {
        var tail: Tail = .empty;
        tail.buf = .fromOwnedSlice(try reader.readSlice(gpa, u8));
        tail.end_flags = try BitVector.read(gpa, reader);
        return tail;
    }

    pub fn write(self: *Tail, writer: *Writer) !void {
        try writer.writeSlice(u8, self.buf.items);
        try self.end_flags.write(writer);
    }

    pub fn get(self: Tail, i: usize) []const u8 {
        std.debug.assert(i < self.buf.items.len);
        const rest = self.buf.items[i..];
        if (self.end_flags.size == 0) {
            const s = std.mem.sliceTo(rest, 0);
            return rest[0..s.len];
        } else {
            var end = i;
            while (self.end_flags.get(end) == 0) : (end += 1) {}
            return self.buf.items[i .. end + 1];
        }
    }

    pub fn size(self: Tail) usize {
        return self.buf.items.len;
    }
    pub fn total_size(self: Tail) usize {
        return self.buf.items.len + self.end_flags.size;
    }

    pub fn restore(self: Tail, state: *LookupState, offset_: usize) !void {
        var offset = offset_;
        std.debug.assert(self.buf.items.len > 0);

        if (self.end_flags.size == 0) {
            const len = std.mem.findSentinel(u8, 0, @ptrCast(self.buf.items[offset..])); // TODO: fix these casts
            try state.key_buf.?.appendSlice(self.buf.items[offset .. offset + len]);
        } else {
            while (true) : (offset += 1) {
                try state.key_buf.?.append(self.buf.items[offset]);

                if (self.end_flags.get(offset) == 1) break;
            }
        }
    }

    pub fn match(self: *const Tail, state: *LookupState, offset: usize, eql: *const fn (a: []const u8, b: []const u8) bool) bool {
        std.debug.assert(self.buf.items.len > 0);
        std.debug.assert(state.query_pos < state.query.str.len);

        const tail_slice = if (self.end_flags.size == 0)
            std.mem.sliceTo(self.buf.items[offset..], 0)
        else blk: {
            var end = offset;
            while (self.end_flags.get(end) == 0) : (end += 1) {}
            break :blk self.buf.items[offset .. end + 1];
        };
        if (state.query_pos + tail_slice.len > state.query.str.len) {
            return false;
        }
        if (!eql(tail_slice, state.query.str[state.query_pos .. state.query_pos + tail_slice.len])) {
            return false;
        }
        state.query_pos += tail_slice.len;
        return true;
    }

    pub fn prefixMatch(self: *const Tail, agent: *PredictiveSearchAgent, offset: usize, eql: *const fn (a: []const u8, b: []const u8) bool) !bool {
        std.debug.assert(self.buf.items.len > 0);
        var state: *LookupState = &agent.lookup;

        const tail_slice = if (self.end_flags.size == 0) std.mem.sliceTo(self.buf.items[offset..], 0) else blk: {
            var end = offset;
            while (self.end_flags.get(end) == 0) : (end += 1) {}
            break :blk self.buf.items[offset .. end + 1];
        };

        const remaining = state.query.str[state.query_pos..];
        const cmp_len = @min(tail_slice.len, remaining.len);
        if (!eql(tail_slice[0..cmp_len], remaining[0..cmp_len])) {
            return false;
        }
        try state.key_buf.?.appendSlice(tail_slice);
        state.query_pos += cmp_len;
        return true;
    }

    pub fn sizeReport(self: *const Tail) void {
        std.log.info("\tbuf: {} kb", .{self.buf.items.len / 1024});
        std.log.info("\tend_flags: {} kb", .{self.end_flags.ioSize() / 1024});
    }

    pub fn deinit(self: *Tail, allocator: std.mem.Allocator) void {
        self.buf.deinit(allocator);
        self.end_flags.deinit(allocator);
    }
};

pub const Entry = struct {
    str: []const u8,
    id: usize = 0,

    pub fn get(self: Entry, i: usize) u8 {
        std.debug.assert(i < self.str.len);
        return self.str[self.str.len - 1 - i];
    }

    pub fn length(self: Entry) usize {
        return self.str.len;
    }

    pub fn lessThanAlpha(_: void, self: Entry, rhs: Entry) bool {
        const min_len = @min(self.str.len, rhs.str.len);
        for (0..min_len) |i| {
            if (self.get(i) != rhs.get(i)) {
                return self.get(i) < rhs.get(i);
            }
        }
        return self.str.len < rhs.str.len;
    }

    pub fn lessThanId(_: void, self: Entry, rhs: Entry) bool {
        return self.id < rhs.id;
    }
};

test "Tail" {
    const allocator = std.testing.allocator;
    var entries: std.ArrayList(Entry) = .empty;
    defer entries.deinit(allocator);

    {
        var res = try Tail.init(allocator, entries.items, .text_tail);
        defer res.offsets.deinit(allocator);
        defer res.tail.deinit(allocator);

        try std.testing.expectEqual(res.tail.size(), 0);
        try std.testing.expectEqual(res.tail.total_size(), res.tail.size());
        try std.testing.expectEqual(res.offsets.items.len, 0);
    }
    try entries.append(allocator, .{ .str = "X" });

    {
        var res = try Tail.init(allocator, entries.items, .text_tail);
        defer res.offsets.deinit(allocator);
        defer res.tail.deinit(allocator);

        try std.testing.expectEqual(res.tail.size(), 2);
        try std.testing.expectEqual(res.tail.total_size(), res.tail.size());

        try std.testing.expectEqual(res.offsets.items.len, entries.items.len);
        try std.testing.expectEqual(res.offsets.items[0], 0);
        try std.testing.expectEqual(res.tail.get(res.offsets.items[0])[0], 'X');
        try std.testing.expectEqual(res.tail.get(res.offsets.items[0] + 1).len, 0);
    }
}

test "Tail text_tail" {
    try testTrie(.text_tail);
}
test "Tail binary_tail" {
    try testTrie(.binary_tail);
}

fn testTrie(mode: TailMode) !void {
    const gpa = std.testing.allocator;
    var entries: std.ArrayList(Entry) = .empty;
    defer entries.deinit(gpa);

    try entries.append(gpa, .{ .str = "abc" });
    try entries.append(gpa, .{ .str = "bc" });
    try entries.append(gpa, .{ .str = "abc" });
    try entries.append(gpa, .{ .str = "c" });
    try entries.append(gpa, .{ .str = "ABC" });
    try entries.append(gpa, .{ .str = "AB" });

    var res = try Tail.init(gpa, entries.items, mode);
    defer res.offsets.deinit(gpa);
    defer res.tail.deinit(gpa);

    std.mem.sort(Entry, entries.items, {}, Entry.lessThanId);

    try std.testing.expectEqual(res.offsets.items.len, entries.items.len);
    for (0..entries.items.len) |i| {
        const slice = res.tail.get(res.offsets.items[i]);
        try std.testing.expectEqualSlices(u8, @ptrCast(entries.items[i].str), slice);
    }
}
