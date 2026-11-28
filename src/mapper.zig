const std = @import("std");

/// Abstraction over where bytes are stored. This can be an mmap'd file or just a byte slice.
pub const Mapper = struct {
    mmap: ?std.Io.File.MemoryMap,
    ptr: [*]u8 align(1),
    avail: u64,

    pub fn fromBytes(bytes: []u8) Mapper {
        return .{ .mmap = null, .ptr = @ptrCast(bytes.ptr), .avail = @intCast(bytes.len) };
    }

    pub fn fromFile(io: std.Io, file: std.Io.File) !Mapper {
        const file_size = (try file.stat(io)).size;

        var mmap = try file.createMemoryMap(io, .{
            .len = @intCast(file_size),
            .protection = .{ .read = true },
        });
        try mmap.read(io);

        return .{ .mmap = mmap, .avail = file_size, .ptr = @ptrCast(mmap.memory.ptr) };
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
        _ = self.mapN(u8, 16);
    }

    pub fn mapVector(self: *Mapper, comptime T: type) std.ArrayList(T) {
        const total_size: usize = @intCast(self.map(u64));

        std.debug.assert(total_size % @sizeOf(T) == 0);

        const size = total_size / @sizeOf(T);
        const objs = self.mapN(T, size);
        self.seek((8 - (total_size % 8)) % 8);

        var buf: std.ArrayList(T) = .initBuffer(objs);
        buf.items.len = size;

        return buf;
    }

    fn seek(self: *Mapper, size: usize) void {
        _ = self.mapN(u8, size);
    }

    fn deinit(self: *Mapper, io: std.Io) void {
        if (self.mmap) |mmap| {
            mmap.destroy(io);
        }
    }
};

/// Wraps std.Io.Writer
pub const Writer = struct {
    writer: *std.Io.Writer,

    pub fn init(writer: *std.Io.Writer) Writer {
        return .{ .writer = writer };
    }

    pub fn writeInt(self: *Writer, comptime T: type, value: T) !void {
        return self.writer.writeInt(T, value, .native); // TODO: what endianness should we use?
    }

    pub fn writeArrayList(self: *Writer, comptime T: type, value: std.ArrayList(T)) !void {
        const total_size: u64 = @intCast(value.items.len * @sizeOf(T));
        try self.writeInt(u64, total_size);

        const items: [*]u8 = @ptrCast(value.items.ptr);
        try self.writer.writeAll(items[0..@intCast(total_size)]);

        // Write zero-padding to align to 8 bytes
        const padding: u64 = (8 - (total_size % 8)) % 8;
        try self.writer.splatByteAll(0, @intCast(padding));
    }
};
