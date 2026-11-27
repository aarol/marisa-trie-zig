const std = @import("std");
const zbench = @import("zbench");

const BitVector = @import("bit_vector.zig").BitVector;

const BitVectorBench = struct {
    bv: *BitVector,
    rank1: []usize,
    random: std.Random,

    fn init(bv: *BitVector, rank1: []usize) BitVectorBench {
        var rand = std.Random.DefaultPrng.init(0);
        return .{ .bv = bv, .rank1 = rank1, .random = rand.random() };
    }

    pub fn run(self: *BitVectorBench, _: std.mem.Allocator) void {
        const i: usize = self.random.uintLessThan(usize, self.bv.size);
        const res = self.bv.rank1(i);
        std.mem.doNotOptimizeAway(res);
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

    for (0..1024 * 1024 * 1024) |_| {
        const b = random.int(u1);
        bv.append(gpa, b) catch @panic("Allocation failed");
        rank1.append(gpa, current_rank) catch @panic("Allocation failed");
        if (b == 1) current_rank += 1;
    }

    bv.build(gpa, true, true) catch @panic("build failed");

    var bench = zbench.Benchmark.init(gpa, .{});
    defer bench.deinit();

    const bv_bench = BitVectorBench.init(&bv, rank1.items);

    try bench.addParam("BitVector rank1", &bv_bench, .{});
    try bench.run(io, stdout);
}

pub fn main(init: std.process.Init) !void {
    const stdout: std.Io.File = .stdout();
    try benchmarkBitVector(init.io, init.gpa, stdout);
}
