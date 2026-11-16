const Entry = @import("entry.zig").Entry;
const BitVector = @import("bit_vector.zig").BitVector;

/// Packs all tail strings into a compact byte buffer, merging suffixes
pub const Tail = struct {
    buf: std.ArrayList(u8),
    end_flags: BitVector,

    pub fn init(allocator: std.mem.Allocator, entries: []Entry, offsets: []u32) !Tail {
        std.debug.assert(entries.len == offsets.len);
        //TODO: binary tail mode?
        for (entries, 0..) |*entry, i| {
            entry.id = i;
        }
        std.mem.sort(Entry, entries, {}, Entry.lessThanAlpha);

        var buf: std.ArrayList(u8) = .empty;

        var dummy: Entry = .{ .str = "" };
        var last: *const Entry = &dummy;

        var i = entries.len;
        while (i > 0) : (i -= 1) {
            var current = &entries[i - 1];
            std.debug.assert(current.length() != 0);
            var match: usize = 0;
            while ((match < current.length()) and (match < last.length()) and (last.get(match) == current.get(match))) {
                match += 1;
            }

            if ((match == current.length()) and (last.length() != 0)) {
                offsets[current.id] = @intCast(offsets[last.id] + last.length() - match);
            } else {
                offsets[current.id] = @intCast(buf.items.len);
                for (1..current.length() + 1) |j| {
                    try buf.append(allocator, current.get(current.length() - j));
                }

                try buf.append(allocator, 0);
                std.debug.assert(buf.items.len <= std.math.maxInt(u32));
            }
            last = current;
        }
        try buf.shrinkToLen(allocator);

        return .{ .buf = buf, .end_flags = .empty };
    }

    pub fn get(self: Tail, i: usize) [:0]const u8 {
        std.debug.assert(i < self.buf.items.len);
        const rest = self.buf.items[i..];
        const s = std.mem.sliceTo(rest, 0);
        return rest[0..s.len :0];
    }

    pub fn size(self: Tail) usize {
        return self.buf.items.len;
    }
    pub fn total_size(self: Tail) usize {
        return self.buf.items.len + self.end_flags.size;
    }

    pub fn io_size(self: Tail) usize {
        const buf_size = @sizeOf(u64) + ((self.total_size() + 7) & ~@as(usize, 0x07));
        return buf_size;
    }

    pub fn deinit(self: *Tail, allocator: std.mem.Allocator) void {
        self.buf.deinit(allocator);
        self.end_flags.deinit(allocator);
    }
};

test "Tail" {
    const allocator = std.testing.allocator;
    var entries: std.ArrayList(Entry) = .empty;
    defer entries.deinit(allocator);

    var offsets: std.ArrayList(u32) = try .initCapacity(allocator, entries.items.len);
    defer offsets.deinit(allocator);
    var tail: Tail = try .init(allocator, entries.items, offsets.items);

    try std.testing.expectEqual(tail.size(), 0);
    try std.testing.expectEqual(tail.total_size(), tail.size());
    try std.testing.expectEqual(offsets.items.len, 0);

    try entries.append(allocator, .{ .str = "X" });
    try offsets.resize(allocator, entries.items.len);
    tail.deinit(allocator);
    tail = try Tail.init(allocator, entries.items, offsets.items);

    try std.testing.expectEqual(tail.size(), 2);
    try std.testing.expectEqual(tail.total_size(), tail.size());

    try std.testing.expectEqual(offsets.items.len, entries.items.len);
    try std.testing.expectEqual(offsets.items[0], 0);
    try std.testing.expectEqual(tail.get(offsets.items[0])[0], 'X');
    try std.testing.expectEqual(tail.get(offsets.items[0] + 1)[0], 0);

    entries.clearRetainingCapacity();
    try entries.append(allocator, .{ .str = "abc" });
    try entries.append(allocator, .{ .str = "bc" });
    try entries.append(allocator, .{ .str = "abc" });
    try entries.append(allocator, .{ .str = "c" });
    try entries.append(allocator, .{ .str = "ABC" });
    try entries.append(allocator, .{ .str = "AB" });

    try offsets.resize(allocator, entries.items.len);
    tail.deinit(allocator);
    tail = try Tail.init(allocator, entries.items, offsets.items);

    std.mem.sort(Entry, entries.items, {}, Entry.lessThanId);

    try std.testing.expectEqual(tail.size(), 11);
    try std.testing.expectEqual(offsets.items.len, entries.items.len);
    for (0..entries.items.len) |i| {
        const slice = tail.get(offsets.items[i]);
        try std.testing.expectEqualSentinel(u8, 0, entries.items[i].str, slice);
    }
    tail.deinit(allocator); 
}

const std = @import("std");
