const std = @import("std");

pub const Key = struct {
    str: []const u8,
    meta: union { weight: f32, terminal: u32 } = .{ .weight = 1 },
    id: usize = 0,

    pub fn set_terminal(self: *Key, terminal: usize) void {
        std.debug.assert(terminal <= std.math.maxInt(u32));
        self.meta.terminal = @intCast(terminal);
    }

    pub fn length(self: Key) usize {
        return self.str.len;
    }
};
