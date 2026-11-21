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
        } else if (std.mem.eql(u8, arg, "build")) {}
    } else {
        @panic("Availalbe commands: build, lookup");
    }
}

fn lookup(io: std.Io, gpa: std.mem.Allocator, filename: []const u8, search_word: []const u8) !void {
    const file = try std.Io.Dir.cwd().openFile(io, filename, .{});
}

fn build(io: std.Io, gpa: std.mem.Allocator) !void {
    var keys = std.ArrayList(marisa.Key).empty;
    defer keys.deinit(init.gpa);

    const file = try std.Io.Dir.cwd().readFileAlloc(init.io, "enwiki-latest-all-titles-in-ns0", init.gpa, .unlimited);

    var lines = std.mem.splitScalar(u8, file, '\n');

    while (lines.next()) |line| {
        try keys.append(init.gpa, .{ .str = line });
    }

    const config: marisa.Config = .{ .num_tries = 1 };
    var trie: marisa.Trie = try .init(init.gpa, keys.items, config);
    defer trie.deinit(init.gpa);

    for (keys.items, 0..) |key, i| {
        var agent: marisa.Agent = .{ .query = .{ .id = i } };
        var state: marisa.State = .init(init.gpa);
        defer state.deinit();
        agent.state = &state;
        try trie.reverseLookup(&agent);
        std.debug.print("{s} -> {s}\n", .{ key.str, agent.key.str });
    }
    for (keys.items) |key| {
        var agent: marisa.Agent = .{ .query = .{ .str = key.str } };
        var state: marisa.State = .init(init.gpa);
        defer state.deinit();
        agent.state = &state;
        const found = try trie.lookup(&agent);
        std.debug.print("lookup({s}) = {}\n", .{ key.str, found });
    }
}
