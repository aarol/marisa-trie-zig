const std = @import("std");

pub const InvalidLinkId = std.math.maxInt(u32);
pub const InvalidKeyId = std.math.maxInt(u32);

pub const Key = struct {
    str: []const u8,
    weight: f32 = 1,
    id: usize = 0,

    pub fn length(self: Key) usize {
        return self.str.len;
    }
};

// Every try of lookup (including common & predictive search)
// require these pieces of state.
pub const LookupState = struct {
    query: union {
        str: []const u8, // Lookup
        id: usize, // Reverse lookup
    },
    query_pos: usize = 0,
    key_buf: ?std.array_list.Managed(u8),
    node_id: usize = 0,
    status: enum { init, inProgress } = .init,
};

// Because predictive search is depth-first, it needs to store data about the previous
// nodes it traverses through.
pub const PredictiveSearchAgent = struct {
    lookup: LookupState,
    // `history` can be thought of as a per-depth cache.
    // Because the children of consecutive nodes are stored contiguously in louds,
    // we can get to the next sibling's children by just incrementing node_id etc.
    // This is more efficient than a stack would be since we don't need to recalculate
    // those via rank/select every time.
    history: std.array_list.Managed(History),
    history_pos: usize = 0,
    status: enum { init, in_progress } = .init,
};

pub const History = struct {
    node_id: usize = 0,
    louds_pos: usize = 0,
    key_pos: usize = 0,
    link_id: usize = InvalidLinkId,
    key_id: usize = InvalidKeyId,
};
