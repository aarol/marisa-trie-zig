const std = @import("std");

const BitVector = @import("bit_vector.zig").BitVector;
const Tail = @import("tail.zig").Tail;
const Entry = @import("tail.zig").Entry;
const LookupState = @import("agent.zig").LookupState;
const PredictiveSearchAgent = @import("agent.zig").PredictiveSearchAgent;
const History = @import("agent.zig").History;
const Key = @import("agent.zig").Key;
const InvalidKeyId = @import("agent.zig").InvalidKeyId;
const InvalidLinkId = @import("agent.zig").InvalidLinkId;
const FlatVector = @import("flat_vector.zig").FlatVector;
const Mapper = @import("mapper.zig").Mapper;
const Writer = @import("mapper.zig").Writer;
const Reader = @import("mapper.zig").Reader;

pub const NodeOrder = enum(u8) {
    label_order,
    weight_order,
};

pub const Config = packed struct(u32) {
    node_order: NodeOrder = NodeOrder.weight_order,
    num_tries: u8 = 3,
    _pad: u16 = 0,

    fn map(mapper: *Mapper) Config {
        return @bitCast(mapper.map(u32));
    }

    fn write(self: Config, writer: *Writer) !void {
        try writer.writeInt(u32, @bitCast(self));
    }

    fn read(reader: *Reader) !Config {
        return @bitCast(try reader.read(u32));
    }
};

pub const MarisaTrie = struct {
    trie: LoudsTrie,

    pub fn build(gpa: std.mem.Allocator, keys: []Key, config: Config) !MarisaTrie {
        const trie = try LoudsTrie.build(gpa, keys, config);
        return .{ .trie = trie };
    }

    pub fn fromBytes(gpa: std.mem.Allocator, bytes: []u8) !MarisaTrie {
        var mapper: Mapper = .init(bytes);
        mapper.mapHeader();
        return .{ .trie = try LoudsTrie.map(gpa, &mapper) };
    }

    pub fn fromReader(gpa: std.mem.Allocator, reader: *std.Io.Reader) !MarisaTrie {
        var marisa_reader: Reader = .init(reader);
        try marisa_reader.readHeader();

        return .{ .trie = try LoudsTrie.read(gpa, &marisa_reader) };
    }

    pub fn save(self: *MarisaTrie, writer: *std.Io.Writer) !void {
        // header
        try writer.writeAll("We love Marisa.\x00");

        var w: Writer = .init(writer);
        try self.trie.write(&w);
    }

    pub fn numTries(self: *MarisaTrie) usize {
        return self.trie.numTries();
    }

    pub fn numKeys(self: *MarisaTrie) usize {
        return self.trie.size();
    }

    pub fn numNodes(self: *MarisaTrie) usize {
        return self.trie.numNodes();
    }

    /// Look up a key in the trie. Returns the id of the of key, or null if not found.
    pub fn lookup(self: *const MarisaTrie, key: []const u8) ?usize {
        return self.trie.lookup(key);
    }

    /// From the ID of a key, look up the key.
    pub fn reverseLookup(self: *const MarisaTrie, gpa: std.mem.Allocator, id: usize) !?[]u8 {
        return self.trie.reverseLookup(gpa, id);
    }

    pub const CommonPrefixIterator = struct {
        state: LookupState,
        trie: *const LoudsTrie,

        pub fn next(self: *CommonPrefixIterator) ?Key {
            return self.trie.commonPrefixSearch(&self.state);
        }
    };
    // Returns an iterator that returns the results of a common prefix search on `key`.
    pub fn commonPrefixSearch(self: *const MarisaTrie, key: []const u8) CommonPrefixIterator {
        const state: LookupState = .{
            .query = .{ .str = key },
            .key_buf = null,
        };
        return .{ .trie = &self.trie, .state = state };
    }

    pub const PredictiveSearchIterator = struct {
        agent: PredictiveSearchAgent,
        trie: *const LoudsTrie,

        pub fn next(self: *PredictiveSearchIterator) !?Key {
            return self.trie.predictiveSearch(&self.agent);
        }

        pub fn deinit(self: *PredictiveSearchIterator) void {
            self.agent.history.deinit();
            self.agent.lookup.key_buf.?.deinit();
        }
    };  
    pub fn predictiveSearch(self: *const MarisaTrie, gpa: std.mem.Allocator, key: []const u8) PredictiveSearchIterator {
        const agent: PredictiveSearchAgent = .{
            .history = .init(gpa),
            .lookup = .{
                .query = .{ .str = key },
                .key_buf = .init(gpa),
            },
        };
        return .{ .trie = &self.trie, .agent = agent };
    }

    // Outputs a trie size analysis to std.log
    pub fn sizeReport(self: *MarisaTrie) void {
        self.trie.sizeReport(1);
    }

    pub fn deinit(self: *MarisaTrie, allocator: std.mem.Allocator) void {
        self.trie.deinit(allocator);
    }
};

const internal = struct {
    const Key = Key_(false);
    const ReverseKey = Key_(true);

    /// If reversed is true, the chars of the keys are in reverse order
    fn Key_(comptime reversed: bool) type {
        return struct {
            const Self = @This();
            str: []const u8,
            meta: blk: {
                // In safe mode, Zig will actually check if we're
                // accessing a field that is not 'active',
                // which we do during trie construction,
                // so disable this check (although it is very nice!).
                @setRuntimeSafety(false);
                break :blk union {
                    weight: f32,
                    terminal: u32,
                };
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
};

const LoudsTrie = struct {
    // Encodes the hierarchy of nodes in a maximally compact way.
    // 10 -> 1 child, 110 -> 2 children
    louds: BitVector,
    // If link_flags[node_id] == 0, then this node has 1 character which is stored in bases[node_id],
    // otherwise it is stored in the next trie or in the tail.
    link_flags: BitVector,
    // Marks whether a node terminates a string.
    terminal_flags: BitVector,
    // Each node has an entry in this array.
    // If link_flags[node_id]=0, then the node has 1 character which is stored in bases.
    // If linnk_flags[node_id]=1, then bases contains the lowest 8 bits of the link id.
    // (the rest is contained in extras).
    bases: std.ArrayList(u8),
    // Number of children of the root node
    num_l1_nodes: usize = 0,
    // Merges and stores suffixes for the trie. It exists only if next_trie is null.
    tail: ?Tail,
    config: Config,
    // For nodes which have a link_id to the next trie, extras contains the bits of the link_id
    // that does not fit in `bases`. Because this is a flat vector, it's element size is
    // only as big as its largest element.
    extras: FlatVector,
    next_trie: ?*LoudsTrie,
    // Whether this was mapped from memory or not.
    // If it is, we must not call any functions that require an allocator
    // which would be illegal behaviour.
    fixed: bool,

    pub const empty: LoudsTrie = .{
        .fixed = false,
        .louds = BitVector.empty,
        .link_flags = BitVector.empty,
        .terminal_flags = BitVector.empty,
        .bases = .empty,
        .tail = null,
        .config = .{},
        .extras = .empty,
        .next_trie = null,
    };

    fn build(allocator: std.mem.Allocator, keyset: []Key, config: Config) !LoudsTrie {
        var trie: LoudsTrie = .empty;
        trie.config = config;
        try trie.build_(allocator, keyset);

        return trie;
    }

    fn map(allocator: std.mem.Allocator, mapper: *Mapper) !LoudsTrie {
        var trie: LoudsTrie = .empty;
        trie.fixed = true;
        trie.louds = BitVector.map(mapper);
        trie.terminal_flags = BitVector.map(mapper);
        trie.link_flags = BitVector.map(mapper);
        trie.bases = mapper.mapArrayList(u8);
        trie.extras = FlatVector.map(mapper);
        trie.tail = Tail.map(mapper);

        if ((trie.link_flags.num_1s != 0) and trie.tail.?.size() == 0) {
            const next_trie = try allocator.create(LoudsTrie);
            next_trie.* = try LoudsTrie.map(allocator, mapper);
            trie.next_trie = next_trie;
        }

        trie.num_l1_nodes = mapper.map(u32);
        trie.config = Config.map(mapper);
        return trie;
    }

    fn read(gpa: std.mem.Allocator, reader: *Reader) !LoudsTrie {
        var trie: LoudsTrie = .empty;
        trie.fixed = false;
        trie.louds = try BitVector.read(gpa, reader);
        trie.terminal_flags = try BitVector.read(gpa, reader);
        trie.link_flags = try BitVector.read(gpa, reader);
        trie.bases = .fromOwnedSlice(try reader.readSlice(gpa, u8));
        trie.extras = try FlatVector.read(gpa, reader);
        trie.tail = try Tail.read(gpa, reader);

        if (trie.link_flags.num_1s != 0 and trie.tail.?.size() == 0) {
            trie.next_trie = try gpa.create(LoudsTrie);
            trie.next_trie.?.* = try LoudsTrie.read(gpa, reader);
        }

        trie.num_l1_nodes = try reader.read(u32);
        trie.config = try Config.read(reader);

        return trie;
    }

    fn write(self: *LoudsTrie, writer: *Writer) !void {
        try self.louds.write(writer);
        try self.terminal_flags.write(writer);
        try self.link_flags.write(writer);
        try writer.writeSlice(u8, self.bases.items);
        try self.extras.write(writer);
        var empty_tail: Tail = .empty;
        try (self.tail orelse empty_tail).write(writer);
        if (self.next_trie) |trie| {
            try trie.write(writer);
        }
        try writer.writeInt(u32, @intCast(self.num_l1_nodes));
        try self.config.write(writer);
    }

    // === TRIE BUILDING

    fn build_(self: *LoudsTrie, allocator: std.mem.Allocator, keyset: []Key) !void {
        var keys: std.ArrayList(internal.Key) = .empty;
        defer keys.deinit(allocator);
        try keys.resize(allocator, keyset.len);

        for (keyset, 0..) |k, i| {
            keys.items[i].str = k.str;
            keys.items[i].meta.weight = k.weight;
        }

        var terminals: std.ArrayList(u32) = .empty;
        defer terminals.deinit(allocator);

        try self.build_trie(internal.Key, allocator, &keys, &terminals, 1);

        // Terminal, id
        const TerminalIdPair = struct {
            u32,
            u32,
        };
        const sortFn = struct {
            fn lessThan(_: void, lhs: TerminalIdPair, rhs: TerminalIdPair) bool {
                if (lhs.@"0" != rhs.@"0") {
                    return lhs.@"0" < rhs.@"0";
                }
                return lhs.@"1" < rhs.@"1";
            }
        }.lessThan;
        const pairs_size = terminals.items.len;
        var pairs: std.ArrayList(TerminalIdPair) = .empty;
        try pairs.resize(allocator, pairs_size);
        defer pairs.deinit(allocator);

        for (0..pairs_size) |i| {
            pairs.items[i] = .{ terminals.items[i], @intCast(i) };
        }
        terminals.clearAndFree(allocator);
        std.mem.sort(TerminalIdPair, pairs.items, {}, sortFn);

        var node_id: usize = 0;
        for (0..pairs_size) |i| {
            while (node_id < pairs.items[i].@"0") {
                try self.terminal_flags.append(allocator, 0);
                node_id += 1;
            }
            if (node_id == pairs.items[i].@"0") {
                try self.terminal_flags.append(allocator, 1);
                node_id += 1;
            }
        }
        while (node_id < self.bases.items.len) {
            try self.terminal_flags.append(allocator, 0);
            node_id += 1;
        }
        try self.terminal_flags.append(allocator, 0);
        try self.terminal_flags.build(allocator, false, true);

        for (0..keyset.len) |i| {
            keyset[pairs.items[i].@"1"].id = self.terminal_flags.rank1(pairs.items[i].@"0");
        }
    }

    fn build_trie(self: *LoudsTrie, comptime KeyT: type, allocator: std.mem.Allocator, keys: *std.ArrayList(KeyT), terminals: *std.ArrayList(u32), trie_id: usize) std.mem.Allocator.Error!void {
        try self.build_current_trie(KeyT, allocator, keys, terminals, trie_id);

        var next_terminals: std.ArrayList(u32) = .empty;
        defer next_terminals.deinit(allocator);
        if (keys.items.len > 0) {
            try self.build_next_trie(KeyT, allocator, keys, &next_terminals, self.config, trie_id);
        }

        // if (self.next_trie != null) {
        //
        // }

        try self.link_flags.build(allocator, false, false);
        var node_id: usize = 0;
        for (0..next_terminals.items.len) |i| {
            while (self.link_flags.get(node_id) == 0) {
                node_id += 1;
            }
            self.bases.items[node_id] = @intCast(next_terminals.items[i] % 256);
            next_terminals.items[i] /= 256;
            node_id += 1;
        }
        self.extras = try .init(allocator, next_terminals.items);
    }

    fn build_current_trie(self: *LoudsTrie, comptime KeyT: type, allocator: std.mem.Allocator, keys: *std.ArrayList(KeyT), terminals: *std.ArrayList(u32), trie_id: usize) !void {
        for (0..keys.items.len) |i| {
            keys.items[i].id = @truncate(i);
        }

        std.mem.sort(KeyT, keys.items, {}, KeyT.lessThan);

        try self.louds.append(allocator, 1);
        try self.louds.append(allocator, 0);
        try self.bases.append(allocator, 0);
        try self.link_flags.append(allocator, 0);

        var next_keys: std.ArrayList(KeyT) = .empty;
        var queue: std.Deque(Range) = .empty;
        defer queue.deinit(allocator);
        var w_ranges: std.ArrayList(WeightedRange) = .empty;
        defer w_ranges.deinit(allocator);

        try queue.pushBack(allocator, .{ .begin = 0, .end = @intCast(keys.items.len), .key_pos = 0 });

        while (queue.popFront()) |r| {
            var range: Range = r;
            const node_id = self.link_flags.size - queue.len - 1;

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
                std.mem.sort(WeightedRange, w_ranges.items, {}, WeightedRange.greaterThan);
            }

            if (node_id == 0) {
                self.num_l1_nodes = w_ranges.items.len;
            }

            for (w_ranges.items) |w_range| {
                var key_pos = w_range.range.key_pos + 1;
                while (key_pos < keys.items[w_range.range.begin].str.len) {
                    var j: usize = w_range.range.begin + 1;
                    while (j < w_range.range.end) : (j += 1) {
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
                    var next_key = KeyT{ .str = keys.items[w_range.range.begin].str, .meta = .{ .weight = w_range.weight } };
                    next_key.substr(w_range.range.key_pos, key_pos - w_range.range.key_pos);
                    try next_keys.append(allocator, next_key);
                }
                var w_next = w_range;
                w_next.range.key_pos = key_pos;
                try queue.pushBack(allocator, w_next.range);
                try self.louds.append(allocator, 1);
            }
            try self.louds.append(allocator, 0);
        }

        try self.louds.append(allocator, 0);
        try self.louds.build(allocator, trie_id == 1, true);
        try self.bases.shrinkToLen(allocator);

        terminals.* = try LoudsTrie.build_terminals(KeyT, allocator, keys.items);

        keys.deinit(allocator);
        keys.* = next_keys;
    }

    fn build_next_trie(self: *LoudsTrie, comptime KeyT: type, allocator: std.mem.Allocator, keys: *std.ArrayList(KeyT), terminals: *std.ArrayList(u32), config: Config, trie_id: usize) !void {
        if (trie_id >= config.num_tries) {
            var entries: std.ArrayList(Entry) = .empty;
            defer entries.deinit(allocator);
            try entries.resize(allocator, keys.items.len);
            for (0..keys.items.len) |i| {
                entries.items[i] = .{ .str = @ptrCast(keys.items[i].str) };
            }
            const result = try Tail.init(allocator, entries.items);
            self.tail = result.tail;
            terminals.* = result.offsets;
            return;
        }

        var next_trie = try allocator.create(LoudsTrie);
        next_trie.* = empty;
        next_trie.config = self.config;

        if (KeyT == internal.ReverseKey) {
            try next_trie.build_trie(KeyT, allocator, keys, terminals, trie_id + 1);
        } else {
            var reverse_keys: std.ArrayList(internal.ReverseKey) = .empty;
            defer reverse_keys.deinit(allocator);
            try reverse_keys.resize(allocator, keys.items.len);
            for (0..keys.items.len) |i| {
                reverse_keys.items[i].str = keys.items[i].str;
                reverse_keys.items[i].meta.weight = keys.items[i].meta.weight;
            }
            try next_trie.build_trie(internal.ReverseKey, allocator, &reverse_keys, terminals, trie_id + 1);
        }
        self.next_trie = next_trie;
    }

    fn build_terminals(comptime KeyT: type, allocator: std.mem.Allocator, keys: []KeyT) !std.ArrayList(u32) {
        var temp: std.ArrayList(u32) = .empty;
        try temp.resize(allocator, keys.len);
        for (0..keys.len) |i| {
            temp.items[keys[i].id] = keys[i].meta.terminal;
        }
        return temp;
    }

    // === BASIC PROPERTIES

    fn numTries(self: LoudsTrie) usize {
        return self.config.num_tries;
    }

    fn numNodes(self: LoudsTrie) usize {
        return (self.louds.size / 2) - 1;
    }

    fn size(self: LoudsTrie) usize {
        return self.terminal_flags.num_1s;
    }

    // === SEARCH OPERATIONS

    fn lookup(self: *const LoudsTrie, key: []const u8) ?usize {
        var state: LookupState = .{ .query = .{ .str = key }, .key_buf = null };

        while (state.query_pos < state.query.str.len) {
            if (!self.findChild(&state)) {
                return null;
            }
        }
        if (self.terminal_flags.get(state.node_id) == 0) {
            return null;
        }

        return self.terminal_flags.rank1(state.node_id);
    }

    fn reverseLookup(self: *const LoudsTrie, gpa: std.mem.Allocator, id: usize) !?[]u8 {
        var state: LookupState = .{ .query = .{ .id = id }, .key_buf = .init(gpa) };
        defer state.key_buf.?.deinit();

        state.node_id = @intCast(self.terminal_flags.select1(state.query.id));

        if (state.node_id == 0) {
            return try state.key_buf.?.toOwnedSlice();
        }

        while (true) {
            if (self.link_flags.get(state.node_id) == 1) {
                const prev_key_len = state.key_buf.?.items.len;
                try self.restore(&state, self.getLink(state.node_id));
                std.mem.reverse(u8, state.key_buf.?.items[prev_key_len..]);
            } else {
                try state.key_buf.?.append(self.bases.items[state.node_id]);
            }

            if (state.node_id <= self.num_l1_nodes) {
                std.mem.reverse(u8, state.key_buf.?.items);
                return try state.key_buf.?.toOwnedSlice();
            }
            state.node_id = @intCast(self.louds.select1(state.node_id) - state.node_id - 1);
        }
    }

    fn commonPrefixSearch(self: *const LoudsTrie, state: *LookupState) ?Key {
        if (state.status == .init) {
            state.status = .inProgress;
            if (self.terminal_flags.get(state.node_id) == 1) {
                return .{
                    .str = state.query.str[0..state.query_pos],
                    .id = self.terminal_flags.rank1(state.node_id),
                };
            }
        }

        while (state.query_pos < state.query.str.len) {
            if (!self.findChild(state)) {
                return null;
            }
            if (self.terminal_flags.get(state.node_id) == 1) {
                return .{
                    .str = state.query.str[0..state.query_pos],
                    .id = self.terminal_flags.rank1(state.node_id),
                };
            }
        }
        return null;
    }

    fn predictiveSearch(self: *const LoudsTrie, agent: *PredictiveSearchAgent) !?Key {
        var state: *LookupState = &agent.lookup;
        if (agent.status == .init) {
            agent.status = .in_progress;
            while (state.query_pos < state.query.str.len) {
                if (try self.predictiveFindChild(agent) == false) {
                    return null;
                }
            }
            const history: History = .{
                .node_id = state.node_id,
                .key_pos = @intCast(state.key_buf.?.items.len),
            };
            try agent.history.append(history);
            agent.history_pos = 1;

            if (self.terminal_flags.get(state.node_id) == 1) {
                return .{
                    .str = state.key_buf.?.items,
                    .id = self.terminal_flags.rank1(state.node_id),
                };
            }
        }

        while (true) {
            if (agent.history_pos == agent.history.items.len) {
                const current: *History = agent.history.lastPtr().?;
                var next: History = .{};
                next.louds_pos = self.louds.select0(current.node_id) + 1;
                next.node_id = next.louds_pos - current.node_id - 1;
                try agent.history.append(next);
            }

            var next: *History = &agent.history.items[agent.history_pos];
            const link_flag = self.louds.get(next.louds_pos);
            next.louds_pos = next.louds_pos + 1;
            if (link_flag == 1) {
                agent.history_pos += 1;
                if (self.link_flags.get(next.node_id) == 1) {
                    next.link_id = @intCast(self.updateLinkId(next.link_id, next.node_id));
                    try self.restore(state, @intCast(self.getLinkWithLinkId(next.node_id, next.link_id)));
                } else {
                    try state.key_buf.?.append(self.bases.items[next.node_id]);
                }
                next.key_pos = @intCast(state.key_buf.?.items.len);

                if (self.terminal_flags.get(next.node_id) == 1) {
                    if (next.key_id == InvalidKeyId) {
                        next.key_id = @intCast(self.terminal_flags.rank1(next.node_id));
                    } else {
                        next.key_id = next.key_id + 1;
                    }
                    return .{ .str = state.key_buf.?.items, .id = next.key_id };
                }
            } else if (agent.history_pos != 1) {
                var current: *History = &agent.history.items[agent.history_pos - 1];
                current.node_id += 1;
                const prev: *History = &agent.history.items[agent.history_pos - 2];
                try state.key_buf.?.resize(prev.key_pos);
                agent.history_pos -= 1;
            } else {
                return null;
            }
        }
    }

    fn predictiveFindChild(self: *const LoudsTrie, agent: *PredictiveSearchAgent) !bool {
        std.debug.assert(agent.lookup.query_pos < agent.lookup.query.str.len);

        var state: *LookupState = &agent.lookup;
        var louds_pos = self.louds.select0(state.node_id) + 1;
        if (self.louds.get(louds_pos) == 0) {
            return false;
        }

        state.node_id = louds_pos - state.node_id - 1;
        var link_id: usize = InvalidLinkId;

        while (true) {
            if (self.link_flags.get(state.node_id) == 1) {
                link_id = self.updateLinkId(link_id, state.node_id);
                const prev_query_pos = state.query_pos;
                if (try self.prefixMatch(agent, self.getLinkWithLinkId(state.node_id, link_id))) {
                    return true;
                }
                if (state.query_pos != prev_query_pos) {
                    return false;
                }
            } else if (self.bases.items[state.node_id] == state.query.str[state.query_pos]) {
                try state.key_buf.?.append(self.bases.items[state.node_id]);
                state.query_pos += 1;
                return true;
            }
            state.node_id += 1;
            louds_pos += 1;
            if (self.louds.get(louds_pos) == 0) break;
        }
        return false;
    }

    fn prefixMatch(self: *const LoudsTrie, agent: *PredictiveSearchAgent, link: usize) std.mem.Allocator.Error!bool {
        if (self.next_trie) |trie| {
            return trie.prefixMatch_(agent, link);
        }
        return self.tail.?.prefixMatch(agent, link);
    }

    fn prefixMatch_(self: *const LoudsTrie, agent: *PredictiveSearchAgent, node_id_: usize) std.mem.Allocator.Error!bool {
        var node_id = node_id_;
        std.debug.assert(agent.lookup.query_pos < agent.lookup.query.str.len);
        std.debug.assert(node_id != 0);

        var state = &agent.lookup;
        while (true) {
            if (self.link_flags.get(node_id) == 1) {
                if (try self.prefixMatch(agent, self.getLink(node_id)) == false) {
                    return false;
                }
            } else if (self.bases.items[node_id] == state.query.str[state.query_pos]) {
                try state.key_buf.?.append(self.bases.items[node_id]);
                state.query_pos += 1;
            } else {
                return false;
            }

            if (node_id <= self.num_l1_nodes) {
                return true;
            }
            node_id = self.louds.select1(node_id) - node_id - 1;

            if (state.query_pos >= state.query.str.len) {
                try self.restore_(state, node_id);
                return true;
            }
        }
    }

    fn restore(self: *const LoudsTrie, state: *LookupState, link: usize) error{OutOfMemory}!void {
        if (self.next_trie) |next| {
            try next.restore_(state, link);
        } else {
            try self.tail.?.restore(state, link);
        }
    }

    fn restore_(self: *const LoudsTrie, state: *LookupState, node_id_: usize) !void {
        var node_id = node_id_;
        std.debug.assert(node_id != 0);

        while (true) {
            if (self.link_flags.get(node_id) == 1) {
                try self.restore(state, self.getLink(node_id));
            } else {
                try state.key_buf.?.append(self.bases.items[node_id]);
            }

            if (node_id <= self.num_l1_nodes) {
                return;
            }
            node_id = self.louds.select1(node_id) - node_id - 1;
        }
    }

    fn getLink(self: *const LoudsTrie, node_id: usize) usize {
        return self.bases.items[node_id] | (self.extras.get(self.link_flags.rank1(node_id)) * 256);
    }

    fn getLinkWithLinkId(self: *const LoudsTrie, node_id: usize, link_id: usize) usize {
        return self.bases.items[node_id] | (self.extras.get(link_id) * 256);
    }

    fn findChild(self: *const LoudsTrie, state: *LookupState) bool {
        std.debug.assert(state.query_pos < state.query.str.len);

        // TODO: cache?

        var louds_pos = self.louds.select0(state.node_id) + 1;
        if (self.louds.get(louds_pos) == 0) {
            return false;
        }
        state.node_id = @intCast(louds_pos - state.node_id - 1);
        var link_id: usize = InvalidLinkId;
        while (true) {
            if (self.link_flags.get(state.node_id) == 1) {
                link_id = self.updateLinkId(link_id, state.node_id);
                const prev_query_pos = state.query_pos;
                if (self.match(state, self.getLinkWithLinkId(state.node_id, link_id))) {
                    return true;
                }
                if (state.query_pos != prev_query_pos) {
                    return false;
                }
            } else if (self.bases.items[state.node_id] ==
                @as(u8, @intCast(state.query.str[state.query_pos])))
            {
                state.query_pos += 1;
                return true;
            }

            state.node_id += 1;
            louds_pos += 1;

            if (self.louds.get(louds_pos) == 0) break;
        }
        return false;
    }

    fn match(self: *const LoudsTrie, state: *LookupState, link: usize) bool {
        if (self.next_trie) |trie| {
            return trie.match_(state, link);
        }
        return self.tail.?.match(state, link);
    }

    fn match_(self: *const LoudsTrie, state: *LookupState, node_id_: usize) bool {
        var node_id = node_id_;
        std.debug.assert(state.query_pos < state.query.str.len);
        std.debug.assert(node_id != 0);

        while (true) {
            // TODO: cache?

            if (self.link_flags.get(node_id) == 1) {
                if (self.next_trie != null) {
                    if (!self.match(state, self.getLink(node_id))) {
                        return false;
                    }
                } else if (!self.tail.?.match(state, self.getLink(node_id))) {
                    return false;
                }
            } else if (self.bases.items[node_id] == state.query.str[state.query_pos]) {
                state.query_pos += 1;
            } else {
                return false;
            }

            if (node_id <= self.num_l1_nodes) {
                return true;
            }
            if (state.query_pos >= state.query.str.len) {
                return false;
            }
            node_id = self.louds.select1(node_id) - node_id - 1;
        }
    }

    fn updateLinkId(self: *const LoudsTrie, link_id: usize, node_id: usize) usize {
        return if (link_id == InvalidLinkId) self.link_flags.rank1(node_id) else link_id + 1;
    }

    fn sizeReport(self: *LoudsTrie, depth: usize) void {
        std.log.info("Trie #{}", .{depth});

        std.log.info("\tlouds: {} kb", .{self.louds.ioSize() / 1024});
        std.log.info("\tlink_flags: {} kb", .{self.link_flags.ioSize() / 1024});
        std.log.info("\tterminal_flags: {} kb", .{self.terminal_flags.ioSize() / 1024});
        std.log.info("\tbases: {} kb", .{self.bases.items.len / 1024});

        std.log.info("\tnum_l1_nodes: {}", .{self.num_l1_nodes});
        std.log.info("\textras: {} kb", .{self.extras.ioSize() / 1024});

        if (self.next_trie) |trie| {
            trie.sizeReport(depth + 1);
        } else {
            if (self.tail) |tail| {
                std.log.info("Tail: ", .{});
                tail.sizeReport();
            }
        }
    }

    fn deinit(self: *LoudsTrie, allocator: std.mem.Allocator) void {
        if (!self.fixed) {
            self.bases.deinit(allocator);
            self.link_flags.deinit(allocator);
            self.terminal_flags.deinit(allocator);
            self.louds.deinit(allocator);
            if (self.tail) |*tail| tail.deinit(allocator);

            self.extras.deinit(allocator);
        }
        if (self.next_trie) |trie| {
            trie.deinit(allocator);
            allocator.destroy(trie);
        }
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

    fn greaterThan(_: void, lhs: WeightedRange, rhs: WeightedRange) bool {
        return lhs.weight > rhs.weight;
    }
};

test "Tiny trie" {
    const allocator = std.testing.allocator;
    var keys = [_]Key{ .{ .str = "batch" }, .{ .str = "bet" }, .{ .str = "chat" }, .{ .str = "check" }, .{ .str = "check" } };
    const config: Config = .{ .num_tries = 1 };
    var trie: MarisaTrie = try .build(allocator, &keys, config);
    defer trie.deinit(allocator);

    try std.testing.expectEqual(1, trie.numTries());
    try std.testing.expectEqual(4, trie.numKeys());
    try std.testing.expectEqual(7, trie.numNodes());

    try std.testing.expectEqual(2, keys[0].id);
    try std.testing.expectEqual(3, keys[1].id);
    try std.testing.expectEqual(1, keys[2].id);
    try std.testing.expectEqual(0, keys[3].id);
    try std.testing.expectEqual(0, keys[4].id);
}

fn makeTestKeyset(allocator: std.mem.Allocator, num_keys: usize) !std.ArrayList(Key) {
    var r = std.Random.DefaultPrng.init(std.testing.random_seed);
    const random = r.random();

    var keyset: std.ArrayList(Key) = .empty;

    const max_key_len = 16;

    for (0..num_keys) |_| {
        const length = random.uintAtMost(usize, max_key_len);
        var key = try allocator.alloc(u8, length);

        for (0..length) |j| {
            key[j] = '0' + random.uintAtMost(u8, 9);
        }
        // key[length] = 0;
        try keyset.append(allocator, .{ .str = key });
    }

    return keyset;
}

fn testLookup(gpa: std.mem.Allocator, trie: *const MarisaTrie, keys: []const Key) !void {
    for (keys) |key| {
        const id = trie.lookup(key.str);
        try std.testing.expectEqual(key.id, id);

        const result_key = try trie.reverseLookup(gpa, key.id) orelse unreachable;
        defer gpa.free(result_key);

        try std.testing.expectEqualSlices(u8, key.str, result_key);
    }
}

fn testCommonPrefixSearch(trie: *const MarisaTrie, keys: []const Key) !void {
    for (0..keys.len) |i| {
        var iter = trie.commonPrefixSearch(keys[i].str);

        const first_key = iter.next() orelse unreachable;
        try std.testing.expect(first_key.id <= keys[i].id);
        var last_key: Key = .{ .str = "" };
        while (iter.next()) |key| {
            try std.testing.expect(key.id <= keys[i].id);
            last_key = key;
        }
        try std.testing.expectEqual(keys[i].id, last_key.id);
    }
}

fn testPredictiveSearch(gpa: std.mem.Allocator, trie: *const MarisaTrie, keys: []const Key) !void {
    for (0..keys.len) |i| {
        var iter = trie.predictiveSearch(gpa, keys[i].str);
        defer iter.deinit();
        const first_key = try iter.next() orelse unreachable;
        try std.testing.expectEqual(keys[i].id, first_key.id);
        while (try iter.next()) |key| {
            try std.testing.expect(key.id > keys[i].id);
        }
    }
}

fn testTrie(gpa: std.mem.Allocator, trie: *MarisaTrie, keys: []const Key) !void {
    try testLookup(gpa, trie, keys);
    try testCommonPrefixSearch(trie, keys);
    try testPredictiveSearch(gpa, trie, keys);
}

test "Small trie" {
    const gpa = std.testing.allocator;
    var keyset: std.ArrayList(Key) = .empty;
    defer keyset.deinit(gpa);

    try keyset.appendSlice(gpa, &.{
        .{ .str = "A" },
        .{ .str = "App" },
        .{ .str = "Apple" },
        .{ .str = "Application" },
    });

    var trie = try MarisaTrie.build(gpa, keyset.items, .{ .num_tries = 2 });
    defer trie.deinit(gpa);

    {
        // Lookup & reverseLookup
        const id = trie.lookup("Apple") orelse unreachable;
        const key_str = try trie.reverseLookup(gpa, id) orelse unreachable;
        defer gpa.free(key_str);

        try std.testing.expectEqualStrings("Apple", key_str);

        try std.testing.expectEqual(null, trie.lookup("Apply"));
    }
}

test "Trie with different depths" {
    const gpa = std.testing.allocator;
    var keyset = try makeTestKeyset(gpa, 1000);
    defer keyset.deinit(gpa);
    defer for (keyset.items) |k| gpa.free(k.str);

    for (1..5) |depth| {
        for (keyset.items) |*k| {
            k.weight = 1.0;
        }
        const config: Config = .{ .num_tries = @intCast(depth) };
        var trie: MarisaTrie = try .build(
            std.testing.allocator,
            keyset.items,
            config,
        );
        defer trie.deinit(std.testing.allocator);
        try std.testing.expectEqual(depth, trie.numTries());
        try std.testing.expect(trie.numKeys() <= keyset.items.len);

        try testTrie(gpa, &trie, keyset.items);
    }
}

test "Trie save and load " {
    const gpa = std.testing.allocator;
    var keyset = try makeTestKeyset(gpa, 1000);
    defer keyset.deinit(gpa);
    defer for (keyset.items) |k| gpa.free(k.str);

    const config: Config = .{ .num_tries = 3 };
    var trie: MarisaTrie = try .build(
        std.testing.allocator,
        keyset.items,
        config,
    );
    defer trie.deinit(std.testing.allocator);
    try std.testing.expectEqual(3, trie.numTries());
    try std.testing.expect(trie.numKeys() <= keyset.items.len);

    try testTrie(gpa, &trie, keyset.items);

    var a_writer = std.Io.Writer.Allocating.init(gpa);
    defer a_writer.deinit();

    try trie.save(&a_writer.writer);

    var mapped_trie = try MarisaTrie.fromBytes(gpa, a_writer.written());
    defer mapped_trie.deinit(gpa);

    try testTrie(gpa, &mapped_trie, keyset.items);
}
