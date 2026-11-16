const BitVector = @import("bit_vector.zig").BitVector;
const Tail = @import("tail.zig").Tail;
const Entry = @import("entry.zig").Entry;

const NodeOrder = enum {
    label_order,
    weight_order,
};

pub const Config = struct {
    node_order: NodeOrder,
    num_tries: usize,

    pub const default: Config = .{
        .node_order = NodeOrder.weight_order,
        .num_tries = 3,
    };
};

pub const MarisaTrie = struct {
    trie: LoudsTrie,

    pub fn init(allocator: std.mem.Allocator, keys: []const Key, config: Config) !MarisaTrie {
        const trie = try LoudsTrie.init(allocator, keys, config, false);
        return .{ .trie = trie };
    }

    pub fn numTries(self: MarisaTrie) usize {
        return self.trie.numTries();
    }
};

pub const Key = struct {
    str: []const u8,
    meta: union { weight: f32, terminal: u32 } = .{ .weight = 0 },

    fn set_terminal(self: *Key, terminal: usize) void {
        std.debug.assert(terminal <= std.math.maxInt(u32));
        self.meta.terminal = @intCast(terminal);
    }

    fn length(self: Key) usize {
        return self.str.len;
    }
};

pub fn InternalKey(comptime reversed: bool) type {
    return struct {
        const Self = @This();
        str: []const u8,
        meta: union {
            weight: f32,
            terminal: u32,
        },
        id: u32 = 0,

        pub fn init(str: []const u8, weight: f32) Self {
            return .{ .str = str, .meta = .{ .weight = weight } };
        }

        pub fn get(self: Self, i: usize) u8 {
            std.debug.assert(i < self.str.len);
            if (comptime reversed) {
                return self.str[self.str.len - 1 - i];
            }
            return self.str[i];
        }

        pub fn substr(self: *Self, pos: usize, len: usize) void {
            std.debug.assert(pos + len <= self.str.len);
            if (comptime reversed) {
                const end = self.str.len - pos;
                self.str = self.str[end - len .. end];
            } else {
                self.str = self.str[pos .. pos + len];
            }
        }

        pub fn lessThan(_: void, lhs: Self, rhs: Self) bool {
            if (comptime !reversed) {
                return std.mem.order(u8, lhs.str, rhs.str) == .lt;
            }
            const min_len = @min(lhs.str.len, rhs.str.len);
            for (0..min_len) |i| {
                const a = lhs.get(i);
                const b = rhs.get(i);
                if (a != b) return a < b;
            }
            return lhs.str.len < rhs.str.len;
        }
    };
}

const LoudsTrie = struct {
    louds: BitVector,
    link_flags: BitVector,
    bases: std.ArrayList(u8),
    num_l1_nodes: usize = 0,
    tail: ?*Tail,
    config: Config,

    pub const empty: LoudsTrie = .{
        .louds = BitVector.empty,
        .link_flags = BitVector.empty,
        .bases = .empty,
        .tail = null,
        .config = .default,
    };
    fn init(allocator: std.mem.Allocator, keyset: []const Key, config: Config, comptime reverse: bool) !LoudsTrie {
        var trie: LoudsTrie = .empty;
        trie.config = config;
        try trie.build_(allocator, keyset, reverse);

        return trie;
    }

    fn build_(self: *LoudsTrie, allocator: std.mem.Allocator, keyset: []const Key, comptime reverse: bool) !void {
        var keys: std.ArrayList(InternalKey(reverse)) = .empty;
        try keys.resize(allocator, keyset.len);

        for (keyset, 0..) |k, i| {
            keys.items[i].str = k.str;
            keys.items[i].meta.weight = k.meta.weight;
        }

        var terminals: std.ArrayList(u32) = .empty;

        try self.build_trie(allocator, false, &keys, &terminals, 1);
    }

    fn build_trie(self: *LoudsTrie, allocator: std.mem.Allocator, comptime reverse: bool, keys: *std.ArrayList(InternalKey(reverse)), terminals: *std.ArrayList(u32), trie_id: usize) !void {
        try self.build_current_trie(allocator, false, keys, terminals, trie_id);
    }

    fn build_current_trie(self: *LoudsTrie, allocator: std.mem.Allocator, comptime reverse: bool, keys: *std.ArrayList(InternalKey(reverse)), terminals: *std.ArrayList(u32), trie_id: usize) !void {
        const Key_ = InternalKey(reverse);
        for (0..keys.items.len) |i| {
            keys.items[i].id = @truncate(i);
        }

        std.mem.sort(Key_, keys.items, {}, Key_.lessThan);

        try self.louds.append(allocator, 1);
        try self.louds.append(allocator, 0);
        try self.bases.append(allocator, 0);
        try self.link_flags.append(allocator, 0);

        var next_keys: std.ArrayList(Key_) = .empty;
        var queue: std.Deque(Range) = .empty;
        var w_ranges: std.ArrayList(WeightedRange) = .empty;

        try queue.pushFront(allocator, .{ .begin = 0, .end = @intCast(keys.items.len), .key_pos = 0 });

        while (queue.popFront()) |r| {
            var range: Range = r;
            const node_id = self.link_flags.size - queue.len;

            while ((range.begin < range.end) and
                (keys.items[range.begin].str.len == range.key_pos))
            {
                keys.items[range.begin].meta.terminal = @intCast(node_id);
                range.begin = range.begin + 1;
            }

            if (range.begin == range.end) {
                try self.louds.append(allocator, 0);
                continue;
            }

            w_ranges.clearRetainingCapacity();
            var weight = keys.items[range.begin].meta.weight;
            for (range.begin + 1..range.end) |i| {
                if (keys.items[i - 1].get(range.key_pos) != keys.items[i].get(range.key_pos)) {
                    try w_ranges.append(allocator, .{ .range = .init(range.begin, @intCast(i), range.key_pos), .weight = weight });
                    range.begin = @intCast(i);
                    weight = 0;
                }
                weight += keys.items[i].meta.weight;
            }
            try w_ranges.append(allocator, .{ .range = range, .weight = weight });

            if (self.config.node_order == NodeOrder.weight_order) {
                std.mem.sort(WeightedRange, w_ranges.items, {}, WeightedRange.lessThan);
            }

            if (node_id == 0) {
                self.num_l1_nodes = w_ranges.items.len;
            }

            for (w_ranges.items) |w_range| {
                var key_pos = w_range.range.key_pos + 1;
                while (key_pos < keys.items[w_range.range.begin].str.len) {
                    var j: usize = 0;
                    for (w_range.range.begin + 1..w_range.range.end) |j_| {
                        j = j_;
                        if (keys.items[j - 1].get(key_pos) != keys.items[j].get(key_pos)) {
                            break;
                        }
                    }

                    if (j < w_range.range.end) {
                        break;
                    }
                    key_pos += 1;
                }

                if (key_pos == w_range.range.key_pos + 1) {
                    try self.bases.append(allocator, keys.items[w_range.range.begin].get(w_range.range.key_pos));
                    try self.link_flags.append(allocator, 0);
                } else {
                    try self.bases.append(allocator, 0);
                    try self.link_flags.append(allocator, 1);
                    var next_key = Key_{ .str = keys.items[w_range.range.begin].str, .meta = .{ .weight = w_range.weight } };
                    next_key.substr(w_range.range.key_pos, key_pos - w_range.range.key_pos);
                    try next_keys.append(allocator, next_key);
                }
                var w_next = w_range;
                w_next.range.key_pos = key_pos;
                try queue.pushFront(allocator, w_next.range);
                try self.louds.append(allocator, 1);
            }
            try self.louds.append(allocator, 0);
        }

        try self.louds.append(allocator, 0);
        try self.louds.build(allocator, trie_id == 1, true);
        try self.bases.shrinkToLen(allocator);

        terminals.* = try LoudsTrie.build_terminals(allocator, reverse, keys.items);

        keys.deinit(allocator);
        keys.* = next_keys;
    }

    fn build_next_trie(self: *LoudsTrie, allocator: std.mem.Allocator, comptime reverse: bool, keys: *std.ArrayList(InternalKey(reverse)), terminals: *std.ArrayList(u32), config: Config, trie_id: usize) !void {
        if (trie_id == config.num_tries) {
            var entries: std.ArrayList(Entry) = .empty;
            entries.resize(allocator, keys.items.len);
            for (0..keys.items.len) |i| {
                entries.items[i].str = keys.items[i].str;
            }
            self.tail = try Tail.init(allocator, entries.items, terminals);
        }
        var reverse_keys: std.ArrayList(InternalKey(true)) = .empty;
        try reverse_keys.resize(allocator, keys.items.len);
        for (0..keys.items.len) |i| {
            reverse_keys.items[i].str = keys.items[i].str;
            reverse_keys.items[i].meta.weight = keys.items[i].meta.weight;
        }
        keys.clearAndFree(allocator);
        var next_trie = try allocator.create(LoudsTrie);
        next_trie.* = empty;
        next_trie.config = self.config;
        next_trie.build_trie(allocator, true, reverse_keys, terminals, trie_id + 1);
    }

    fn build_terminals(allocator: std.mem.Allocator, comptime reverse: bool, keys: []InternalKey(reverse)) !std.ArrayList(u32) {
        var temp: std.ArrayList(u32) = .empty;
        try temp.resize(allocator, keys.len);
        for (0..keys.len) |i| {
            temp.items[keys[i].id] = keys[i].meta.terminal;
        }
        return temp;
    }

    fn numTries(self: LoudsTrie) usize {
        return self.config.num_tries;
    }
};

const Range = struct {
    begin: u32 = 0,
    end: u32 = 0,
    key_pos: u32 = 0,

    pub fn init(begin: u32, end: u32, key_pos: u32) Range {
        return .{ .begin = begin, .end = end, .key_pos = key_pos };
    }
};

const WeightedRange = struct {
    range: Range,
    weight: f32 = 0.0,

    fn lessThan(_: void, lhs: WeightedRange, rhs: WeightedRange) bool {
        return lhs.weight < rhs.weight;
    }
};

const std = @import("std");
