const std = @import("std");
const Key = @import("key.zig").Key;
const InvalidKeyId = @import("key.zig").InvalidKeyId;
const InvalidLinkId = @import("key.zig").InvalidLinkId;

pub const Query = struct {
    str: []const u8 = "",
    id: usize = 0,
};

pub const Agent = struct {
    query: Query = .{},
    key: Key = .{ .str = "" },
    state: ?*State = null,

    pub fn setQuery(self: *Agent, query: []const u8) void {
        if (self.state) |state| state.reset();
        self.query.str = query;
    }

    pub fn setQueryId(self: *Agent, id: usize) void {
        if (self.state) |state| state.reset();
        self.query.id = id;
    }
};

pub const State = struct {
    key_buf: std.array_list.Managed(u8),
    history: std.array_list.Managed(History),
    node_id: usize = 0,
    query_pos: usize = 0,
    history_pos: usize = 0,
    status: StatusCode = .ReadyToAll,

    pub fn init(allocator: std.mem.Allocator) State {
        return .{
            .key_buf = .init(allocator),
            .history = .init(allocator),
        };
    }

    pub fn reset(self: *State) void {
        self.status = .ReadyToAll;
    }
    pub fn lookupInit(self: *State) void {
        self.node_id = 0;
        self.query_pos = 0;
        self.status = .ReadyToAll;
    }
    pub fn reverseLookupInit(self: *State) !void {
        try self.key_buf.resize(0);
        try self.key_buf.ensureTotalCapacity(32);
        self.status = .ReadyToAll;
    }
    pub fn commonPrefixSearchInit(self: *State) void {
        self.node_id = 0;
        self.query_pos = 0;
        self.status = .ReadyToCommonPrefixSearch;
    }
    pub fn predictiveSearchInit(self: *State) !void {
        try self.key_buf.resize(0);
        try self.key_buf.ensureTotalCapacity(32);
        try self.history.resize(0);
        try self.history.ensureTotalCapacity(4);
        self.node_id = 0;
        self.query_pos = 0;
        self.history_pos = 0;
        self.status = .ReadyToPredictiveSearch;
    }

    pub fn deinit(self: *State) void {
        self.key_buf.deinit();
        self.history.deinit();
    }
};

pub const StatusCode = enum {
    ReadyToAll,
    ReadyToCommonPrefixSearch,
    ReadyToPredictiveSearch,
    EndOfCommonPrefixSearch,
    EndOfPredictiveSearch,
};

pub const History = struct {
    node_id: usize = 0,
    louds_pos: usize = 0,
    key_pos: usize = 0,
    link_id: usize = InvalidLinkId,
    key_id: usize = InvalidKeyId,
};
