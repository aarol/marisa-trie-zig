const std = @import("std");
const Io = std.Io;

const marisa = @import("marisa");

pub fn main(init: std.process.Init) !void {
    var keys: [1]marisa.Key = .{.{ .str = "Hello" }};
    const config: marisa.Config = .{};
    var trie: marisa.Trie = try .init(init.gpa, &keys, config);
    defer trie.deinit(init.gpa);
    std.debug.print("{}\n", .{trie.numTries()});
}
