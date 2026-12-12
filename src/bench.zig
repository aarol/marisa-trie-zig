const std = @import("std");
const zbench = @import("zbench");

const BitVector = @import("bit_vector.zig").BitVector;

const BitVectorRank1 = struct {
    bv: *BitVector,
    rank1: []usize,
    random: std.Random,
    use_poppy: bool,

    fn init(bv: *BitVector, rank1: []usize, use_poppy: bool) BitVectorRank1 {
        var rand = std.Random.DefaultPrng.init(0);
        return .{ .bv = bv, .rank1 = rank1, .random = rand.random(), .use_poppy = use_poppy };
    }

    pub fn run(self: *BitVectorRank1, _: std.mem.Allocator) void {
        for (0..self.bv.size) |i| {
            const res = if (self.use_poppy) self.bv.rank1(i) else self.bv.rank1_old(i);
            std.mem.doNotOptimizeAway(res);
        }
    }
};

const BitVectorSelect1 = struct {
    bv: *BitVector,
    random: std.Random,
    use_poppy: bool,

    fn init(bv: *BitVector, use_poppy: bool) BitVectorSelect1 {
        var rand = std.Random.DefaultPrng.init(0);
        return .{ .bv = bv, .random = rand.random(), .use_poppy = use_poppy };
    }

    pub fn run(self: *BitVectorSelect1, _: std.mem.Allocator) void {
        // const i: usize = self.random.uintLessThan(usize, self.bv.num_1s);
        for (0..self.bv.num_1s) |i| {
            const res = if (self.use_poppy) self.bv.select1(i) else self.bv.select1_old(i);
            std.mem.doNotOptimizeAway(res);
        }
    }
};

fn benchmarkBitVector(io: std.Io, gpa: std.mem.Allocator, stdout: std.Io.File) !void {
    var bv: BitVector = .empty;
    defer bv.deinit(gpa);

    var current_rank: usize = 0;
    var rank1: std.ArrayList(usize) = .empty;
    defer rank1.deinit(gpa);

    var rand = std.Random.DefaultPrng.init(0);
    var random = rand.random();

    for (0..1024 * 1024) |_| {
        const b = random.int(u1);
        bv.append(gpa, b) catch @panic("Allocation failed");
        rank1.append(gpa, current_rank) catch @panic("Allocation failed");
        if (b == 1) current_rank += 1;
    }

    bv.build(gpa, true, true) catch @panic("build failed");

    var bench = zbench.Benchmark.init(gpa, .{});
    defer bench.deinit();

    const bv_rank1 = BitVectorRank1.init(&bv, rank1.items, false);
    const bv_rank1_poppy = BitVectorRank1.init(&bv, rank1.items, true);
    const bv_select1 = BitVectorSelect1.init(&bv, false);
    const bv_select1_poppy = BitVectorSelect1.init(&bv, true);

    try bench.addParam("BitVector rank1", &bv_rank1, .{});
    try bench.addParam("BitVector rank1 poppy", &bv_rank1_poppy, .{});
    try bench.addParam("BitVector select1", &bv_select1, .{});
    try bench.addParam("BitVector select1 poppy", &bv_select1_poppy, .{});
    try bench.run(io, stdout);
}

pub fn main(init: std.process.Init) !void {
    const stdout: std.Io.File = .stdout();
    try benchmarkBitVector(init.io, init.gpa, stdout);
}
