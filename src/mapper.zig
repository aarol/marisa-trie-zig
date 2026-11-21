const std = @import("std");

pub const Mapper = struct {
    mmap: std.Io.File.MemoryMap,
    avail: u64,

    pub fn open(io: std.Io, file: std.Io.File) !Mapper {
        const file_size = (try file.stat(io)).size;

        var mmap = try file.createMemoryMap(io, .{
            .len = file_size,
            .protection = .{ .read = true },
        });
        try mmap.read(io);

        return .{ .mmap = mmap, .avail = file_size };
    }
    pub fn map(self: *Mapper, comptime T: type, obj: *T) void {
        obj.* = @ptrCast(self.mapData(@sizeOf(T)));
    }

    pub fn mapN(self: *Mapper, comptime T: type, objs: *[]T, num_objs: usize) void {
        objs.* = @ptrCast(self.mapData(@bitSizeOf(T) * num_objs));
    }

    pub fn mapHeader(self: *Mapper) void {
        var ptr: [*]u8 = null;
        self.map(u8, &ptr, 16);
    }

    pub fn mapVector(self: *Mapper, comptime T: type) std.ArrayList(T) {
        var total_size: u64 = 0;
        self.map(u64, &total_size);
        std.debug.assert(total_size % @sizeOf(T) == 0);

        const size = total_size / @bitSizeOf(T);
        var objs: *[]T = undefined;
        self.map(T, &objs, size);
        self.seek((8 - (total_size % 8)) % 8);

        var buf: std.ArrayList(T) = .initBuffer(objs);
        buf.items.len = size;

        return buf;
    }

    fn mapData(self: *Mapper, size: usize) [*]u8 {
        std.debug.assert(size <= self.avail);
        const data = self.mmap.memory.ptr;
        self.mmap.memory.ptr += size;
        self.avail -= size;
        return data;
    }

    fn seek(self: *Mapper, size: usize) void {
        _ = self.mapData(size);
    }
};
