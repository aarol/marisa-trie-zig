const std = @import("std");
const Io = std.Io;

const marisa = @import("marisa");

pub fn main(init: std.process.Init) !void {
    var args_iter = init.minimal.args.iterate();
    _ = args_iter.skip();

    if (args_iter.next()) |arg| {
        if (std.mem.eql(u8, arg, "lookup")) {
            const filename = args_iter.next();
            const search_word = args_iter.next();
            if (filename == null or search_word == null) {
                @panic("arguments: filename, search_word");
            }
            try lookup(init.io, init.gpa, filename.?, search_word.?);
        } else if (std.mem.eql(u8, arg, "build")) {
            try build(init.io, init.gpa);
        }
    } else {
        @panic("Availalbe commands: build, lookup");
    }
}

fn lookup(io: std.Io, gpa: std.mem.Allocator, filename: []const u8, search_word: []const u8) !void {
    const file = try std.Io.Dir.cwd().openFile(io, filename, .{});

    var mapper: marisa.Mapper = try .open(io, file);
    var trie = marisa.Trie.map(&mapper);

    var agent: marisa.Agent = .{};
    agent.query.str = search_word;
    var state: marisa.State = .init(gpa);
    defer state.deinit();
    agent.state = &state;

    const found = try trie.lookup(&agent);
    if (found) {
        std.debug.print("Found!\n", .{});
    } else {
        std.debug.print("Not found\n", .{});
    }
}

fn build(io: std.Io, gpa: std.mem.Allocator) !void {
    var keys = std.ArrayList(marisa.Key).empty;
    defer keys.deinit(gpa);

    const input = try std.Io.Dir.cwd().readFileAlloc(io, "enwiki-latest-all-titles-in-ns0", gpa, .unlimited);
    defer gpa.free(input);

    var lines = std.mem.splitScalar(u8, input, '\n');

    var iters: usize = 0;
    while (lines.next()) |line| {
        if (iters > 1000) break;
        iters += 1;
        try keys.append(gpa, .{ .str = line });
    }

    const config: marisa.Config = .{ .num_tries = 1 };
    var trie: marisa.Trie = try .init(gpa, keys.items, config);
    defer trie.deinit(gpa);

    const file = try std.Io.Dir.cwd().createFile(io, "keyset.dic", .{});
    defer file.close(io);

    var buf: [4096]u8 = undefined;
    var writer = file.writer(io, &buf);

    try trie.save(&writer.interface);
    try writer.flush();
}
