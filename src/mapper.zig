const std = @import("std");

const marisa_header = "We love Marisa.\x00";

/// Abstraction over where bytes are stored. This can be an mmap'd file or just a byte slice.
pub const Mapper = struct {
    ptr: [*]u8 align(1),
    avail: u64,

    pub fn init(bytes: []u8) Mapper {
        return .{ .ptr = @ptrCast(bytes.ptr), .avail = @intCast(bytes.len) };
    }

    pub fn map(self: *Mapper, comptime T: type) T {
        // Here we need to make sure that ptr actually has the alignment that the type is expecting
        const ptr: *const T = @ptrCast(@alignCast(self.ptr));
        self.ptr += @sizeOf(T);
        return ptr.*;
    }

    pub fn mapN(self: *Mapper, comptime T: type, num_objs: usize) []T {
        // Here we need to make sure that ptr actually has the alignment that the type is expecting
        const objs: [*]T = @ptrCast(@alignCast(self.ptr));
        self.ptr += @sizeOf(T) * num_objs;

        return objs[0..num_objs];
    }

    pub fn mapHeader(self: *Mapper) void {
        const header = self.mapN(u8, 16);
        if (!std.mem.eql(u8, header, marisa_header)) {
            @panic("Invalid header in input");
        }
    }

    pub fn mapSlice(self: *Mapper, comptime T: type) []T {
        const total_size: usize = @intCast(self.map(u64));

        std.debug.assert(total_size % @sizeOf(T) == 0);

        const size = total_size / @sizeOf(T);
        const objs = self.mapN(T, size);
        self.seek((8 - (total_size % 8)) % 8);
        return objs;
    }

    pub fn mapArrayList(self: *Mapper, comptime T: type) std.ArrayList(T) {
        const objs = self.mapSlice(T);
        var buf: std.ArrayList(T) = .initBuffer(objs);
        buf.items.len = objs.len;

        return buf;
    }

    fn seek(self: *Mapper, size: usize) void {
        _ = self.mapN(u8, size);
    }
};

/// Wraps std.Io.Writer
pub const Writer = struct {
    writer: *std.Io.Writer,

    pub fn init(writer: *std.Io.Writer) Writer {
        return .{ .writer = writer };
    }

    pub fn writeInt(self: Writer, comptime T: type, value: T) !void {
        return self.writer.writeInt(T, value, .native); // TODO: what endianness should we use?
    }

    pub fn writeSlice(self: Writer, comptime T: type, value: []const T) !void {
        const total_size: u64 = @intCast(value.len * @sizeOf(T));
        try self.writeInt(u64, total_size);

        const items: [*]const u8 = @ptrCast(value.ptr);
        try self.writer.writeAll(items[0..@intCast(total_size)]);

        // Write zero-padding to align to 8 bytes
        const padding: u64 = (8 - (total_size % 8)) % 8;
        try self.writer.splatByteAll(0, @intCast(padding));
    }
};

/// Wraps std.Io.Reader
pub const Reader = struct {
    reader: *std.Io.Reader,

    pub fn init(reader: *std.Io.Reader) Reader {
        return .{ .reader = reader };
    }

    pub fn read(self: Reader, comptime T: type) !T {
        var buf: [@sizeOf(T)]u8 align(@sizeOf(T)) = undefined;
        try self.reader.readSliceAll(&buf);
        return @as(*T, @ptrCast(&buf)).*;
    }

    pub fn readN(self: Reader, comptime T: type, gpa: std.mem.Allocator, num_objs: usize) ![]T {
        var items = try gpa.alloc(T, num_objs);
        try self.reader.readSliceAll(@ptrCast(items[0..num_objs]));

        return items;
    }

    pub fn readHeader(self: Reader) !void {
        const header = try self.reader.take(16);
        if (!std.mem.eql(u8, header, marisa_header)) {
            @panic("Invalid header in input");
        }
    }

    pub fn readSlice(self: Reader, gpa: std.mem.Allocator, comptime T: type) ![]T {
        const total_size = try self.reader.takeInt(u64, .native);
        const num_objs = total_size / @sizeOf(T);
        const items = try self.readN(T, gpa, @intCast(num_objs));

        _ = try self.reader.discardShort(@intCast((8 - (total_size % 8)) % 8));

        return items;
    }
};
