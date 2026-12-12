// Vector that has the minimum element size required to represent all values

const std = @import("std");

const Mapper = @import("mapper.zig").Mapper;
const Writer = @import("mapper.zig").Writer;
const Reader = @import("mapper.zig").Reader;

pub const FlatVector = struct {
    const Unit = u64;
    const WordSize = @bitSizeOf(Unit);

    units: std.ArrayList(Unit),
    value_size: usize,
    mask: u32,
    size: usize,

    pub const empty: FlatVector = .{
        .units = .empty,
        .value_size = 0,
        .mask = 0,
        .size = 0,
    };

    pub fn init(allocator: std.mem.Allocator, values: []const u32) !FlatVector {
        var max_value = if (values.len > 0) std.mem.max(u32, values) else 0;

        var value_size: usize = 0;
        while (max_value != 0) {
            value_size += 1;
            max_value >>= 1;
        }

        var num_units: usize = if (values.len == 0) 0 else (64 / WordSize);
        if (value_size != 0) {
            num_units = ((value_size * values.len) + (WordSize - 1)) / WordSize;
            num_units += num_units % (64 / WordSize);
        }

        var units: std.ArrayList(Unit) = .empty;
        try units.resize(allocator, num_units);
        @memset(units.items, 0);

        if (num_units > 0) {
            units.lastPtr().?.* = 0;
        }

        var mask: u32 = 0;
        if (value_size != 0) {
            mask = @as(u32, std.math.maxInt(u32)) >> @intCast(32 - value_size);
        }

        var self: FlatVector = .{
            .units = units,
            .value_size = value_size,
            .mask = mask,
            .size = values.len,
        };
        for (values, 0..) |v, i| {
            self.set(i, v);
        }

        return self;
    }

    pub fn map(mapper: *Mapper) FlatVector {
        var fv: FlatVector = .empty;

        fv.units = mapper.mapArrayList(Unit);
        fv.value_size = mapper.map(u32);

        std.debug.assert(fv.value_size <= 32);

        fv.mask = mapper.map(u32);
        fv.size = @intCast(mapper.map(u64));
        return fv;
    }

    pub fn read(gpa: std.mem.Allocator, reader: *Reader) !FlatVector {
        var fv: FlatVector = .empty;
        fv.units = .fromOwnedSlice(try reader.readSlice(gpa, Unit));
        fv.value_size = try reader.read(u32);
        std.debug.assert(fv.value_size <= 32);

        fv.mask = try reader.read(u32);
        fv.size = @intCast(try reader.read(u64));
        return fv;
    }

    pub fn write(self: *FlatVector, writer: *Writer) !void {
        try writer.writeSlice(Unit, self.units.items);
        try writer.writeInt(u32, @intCast(self.value_size));
        try writer.writeInt(u32, self.mask);
        try writer.writeInt(u64, self.size);
    }

    pub fn get(self: *const FlatVector, i: usize) u32 {
        std.debug.assert(i < self.size);

        const pos = i * self.value_size;
        const unit_id = pos / WordSize;
        const unit_offset = pos % WordSize;

        const units = self.units.items;
        if ((unit_offset + self.value_size) <= WordSize) {
            const mask_u64: u64 = @intCast(self.mask);
            return @intCast((units[unit_id] >> @intCast(unit_offset)) & mask_u64);
        }
        const a: u64 = units[unit_id] >> @intCast(unit_offset);
        const b: u64 = units[unit_id + 1] << @intCast(WordSize - unit_offset);
        return @intCast((a | b) & self.mask);
    }

    fn set(self: *FlatVector, i: usize, value: u32) void {
        std.debug.assert(i < self.size);
        std.debug.assert(value <= self.mask);

        const pos = i * self.value_size;
        const unit_id = pos / WordSize;
        const unit_offset = pos % WordSize;

        const units = self.units.items;
        units[unit_id] &= ~(@as(Unit, @intCast(self.mask)) << @intCast(unit_offset));
        units[unit_id] |= (@as(Unit, @intCast(value & self.mask)) << @intCast(unit_offset));
        if ((unit_offset + self.value_size) > WordSize) {
            units[unit_id + 1] &= ~(@as(Unit, @intCast(self.mask)) >> @intCast(WordSize - unit_offset));
            units[unit_id + 1] |= @as(Unit, @intCast(value & self.mask)) >> @intCast(WordSize - unit_offset);
        }
    }

    pub fn ioSize(self: *FlatVector) usize {
        return self.units.items.len * @sizeOf(Unit);
    }

    pub fn deinit(self: *FlatVector, allocator: std.mem.Allocator) void {
        self.units.deinit(allocator);
    }
};

test FlatVector {
    const allocator = std.testing.allocator;
    const expectEqual = std.testing.expectEqual;

    var values: std.ArrayList(u32) = .empty;
    defer values.deinit(allocator);

    var vec: FlatVector = try .init(allocator, values.items);

    try expectEqual(0, vec.value_size);
    try expectEqual(0, vec.mask);
    try expectEqual(0, vec.size);

    try values.append(allocator, 0);
    vec.deinit(allocator);
    vec = try .init(allocator, values.items);

    try expectEqual(0, vec.value_size);
    try expectEqual(0, vec.mask);
    try expectEqual(1, vec.size);
    try expectEqual(0, vec.get(0));

    try values.append(allocator, 255);
    vec.deinit(allocator);
    vec = try .init(allocator, values.items);

    try expectEqual(8, vec.value_size);
    try expectEqual(0xFF, vec.mask);
    try expectEqual(2, vec.size);
    try expectEqual(0, vec.get(0));
    try expectEqual(255, vec.get(1));

    try values.append(allocator, 65536);
    vec.deinit(allocator);
    vec = try .init(allocator, values.items);

    try expectEqual(17, vec.value_size);
    try expectEqual(0x1FFFF, vec.mask);
    try expectEqual(3, vec.size);
    try expectEqual(0, vec.get(0));
    try expectEqual(255, vec.get(1));
    try expectEqual(65536, vec.get(2));

    vec.deinit(allocator);
}

fn randomValues(gpa: std.mem.Allocator) !std.ArrayList(u32) {
    var values: std.ArrayList(u32) = .empty;

    var r = std.Random.DefaultPrng.init(std.testing.random_seed);
    const random = r.random();
    for (0..10000) |_| {
        try values.append(gpa, random.int(u32));
    }
    return values;
}

fn testFlatVec(fv: *const FlatVector, actual: []u32) !void {
    try std.testing.expectEqual(actual.len, fv.size);
    for (actual, 0..) |v, i| {
        try std.testing.expectEqual(v, fv.get(i));
    }
}

test "FlatVector random numbers" {
    const gpa = std.testing.allocator;

    var values = try randomValues(gpa);
    defer values.deinit(gpa);

    var vec: FlatVector = try .init(gpa, values.items);
    defer vec.deinit(gpa);
}

test "FlatVector write & map" {
    const gpa = std.testing.allocator;

    var values = try randomValues(gpa);
    defer values.deinit(gpa);

    var vec: FlatVector = try .init(gpa, values.items);
    defer vec.deinit(gpa);

    var a_writer: std.Io.Writer.Allocating = .init(gpa);
    defer a_writer.deinit();
    var marisa_writer: Writer = .init(&a_writer.writer);

    try vec.write(&marisa_writer);

    var mapper: Mapper = .init(a_writer.written());

    var read_vec: FlatVector = .map(&mapper);

    try testFlatVec(&read_vec, values.items);
}

test "FlatVector write & read" {
    const gpa = std.testing.allocator;

    var values = try randomValues(gpa);
    defer values.deinit(gpa);

    var vec: FlatVector = try .init(gpa, values.items);
    defer vec.deinit(gpa);

    var a_writer: std.Io.Writer.Allocating = .init(gpa);
    defer a_writer.deinit();

    var marisa_writer: Writer = .init(&a_writer.writer);

    try vec.write(&marisa_writer);

    var io_reader = std.Io.Reader.fixed(a_writer.written());
    var marisa_reader: Reader = .init(&io_reader);

    var read_vec: FlatVector = try .read(gpa, &marisa_reader);
    defer read_vec.deinit(gpa);
    try testFlatVec(&read_vec, values.items);
}
