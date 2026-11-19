const std = @import("std");
const Io = std.Io;

const marisa = @import("marisa");

pub fn main(init: std.process.Init) !void {
    var keys = std.ArrayList(marisa.Key).empty;

    try keys.append(init.gpa, .{ .str = "Hello" });
    try keys.append(init.gpa, .{ .str = "Wombat" });
    try keys.append(init.gpa, .{ .str = "World" });

    defer keys.deinit(init.gpa);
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
}
