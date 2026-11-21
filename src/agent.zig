const std = @import("std");
const Key = @import("key.zig").Key;

pub const Query = struct {
    str: []const u8 = "",
    id: usize = 0,
};

pub const Agent = struct {
    query: Query = .{},
    key: Key = .{ .str = "" },
    state: ?*State = null,
};

pub const State = struct {
    key_buf: std.array_list.Managed(u8),
    node_id: u32 = 0,
    query_pos: u32 = 0,
    status_code: StatusCode = .ReadyToAll,

    pub fn init(allocator: std.mem.Allocator) State {
        return .{ .key_buf = .init(allocator) };
    }

    pub fn reset(self: *State) void {
        self.status_code = .ReadyToAll;
    }
    pub fn lookupInit(self: *State) void {
        self.node_id = 0;
        self.query_pos = 0;
        self.status_code = .ReadyToAll;
    }
    pub fn reverseLookupInit(self: *State) !void {
        try self.key_buf.resize(0);
        try self.key_buf.ensureTotalCapacity(32);
        self.status_code = .ReadyToAll;
    }
    pub fn commonPrefixSearchInit(self: *State) void {
        self.node_id = 0;
        self.query_pos = 0;
        self.status_code = .ReadyToCommonPrefixSearch;
    }
    pub fn predictiveSearchInit(self: *State) void {
        try self.key_buf.resize(0);
        try self.key_buf.ensureTotalCapacity(32);
        self.node_id = 0;
        self.query_pos = 0;
        self.status_code = .ReadyToPredictiveSearch;
    }

    pub fn deinit(self: *State) void {
        self.key_buf.deinit();
    }
};

pub const StatusCode = enum {
    ReadyToAll,
    ReadyToCommonPrefixSearch,
    ReadyToPredictiveSearch,
    EndOfCommonPrefixSearch,
    EndOfPredictiveSearch,
};
