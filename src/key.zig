const std = @import("std");

pub const Key = struct {
    str: []const u8,
    weight: f32 = 1,
    id: usize = 0,

    pub fn length(self: Key) usize {
        return self.str.len;
    }
};
