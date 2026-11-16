pub const Entry = struct {
    str: [:0]const u8,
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

const std = @import("std");
