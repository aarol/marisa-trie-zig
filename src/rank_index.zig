const std = @import("std");

// Using an extern struct will pad it to 16 bytes which is required for alignment
pub const RankIndex = extern struct {
    abs: u32 = 0,
    rel_lo: u32,
    rel_hi: u32,

    pub fn set_rel1(self: *RankIndex, value: u32) void {
        std.debug.assert(value <= 64);
        self.rel_lo = @intCast((self.rel_lo & ~@as(u32, 0x7F)) | (value & 0x7F));
    }
    pub fn set_rel2(self: *RankIndex, value: u32) void {
        std.debug.assert(value <= 128);
        self.rel_lo = @intCast((self.rel_lo & ~@as(u32, 0xFF << 7)) |
            ((value & 0xFF) << 7));
    }
    pub fn set_rel3(self: *RankIndex, value: u32) void {
        std.debug.assert(value <= 192);
        self.rel_lo = @intCast((self.rel_lo & ~@as(u32, 0xFF << 15)) |
            ((value & 0xFF) << 15));
    }
    pub fn set_rel4(self: *RankIndex, value: u32) void {
        std.debug.assert(value <= 256);
        self.rel_lo = @intCast((self.rel_lo & ~@as(u32, 0x1FF << 23)) |
            ((value & 0x1FF) << 23));
    }
    pub fn set_rel5(self: *RankIndex, value: u32) void {
        std.debug.assert(value <= 320);
        self.rel_hi = @intCast((self.rel_hi & ~@as(u32, 0x1FF)) | (value & 0x1FF));
    }
    pub fn set_rel6(self: *RankIndex, value: u32) void {
        std.debug.assert(value <= 384);
        self.rel_hi = @intCast((self.rel_hi & ~@as(u32, 0x1FF << 9)) |
            ((value & 0x1FF) << 9));
    }
    pub fn set_rel7(self: *RankIndex, value: u32) void {
        std.debug.assert(value <= 448);
        self.rel_hi = @intCast((self.rel_hi & ~@as(u32, 0x1FF << 18)) |
            ((value & 0x1FF) << 18));
    }

    pub fn rel1(self: *RankIndex) usize {
        return self.rel_lo & 0x7F;
    }
    pub fn rel2(self: *RankIndex) usize {
        return (self.rel_lo >> 7) & 0xFF;
    }
    pub fn rel3(self: *RankIndex) usize {
        return (self.rel_lo >> 15) & 0xFF;
    }
    pub fn rel4(self: *RankIndex) usize {
        return (self.rel_lo >> 23) & 0x1FF;
    }
    pub fn rel5(self: *RankIndex) usize {
        return self.rel_hi & 0x1FF;
    }
    pub fn rel6(self: *RankIndex) usize {
        return (self.rel_hi >> 9) & 0x1FF;
    }
    pub fn rel7(self: *RankIndex) usize {
        return (self.rel_hi >> 18) & 0x1FF;
    }
};
