const std = @import("std");
const Io = std.Io;

const marisa = @import("marisa");

pub fn main(init: std.process.Init) !void {
    const keys: [1]marisa.Key = .{.{ .str = "Hello" }};
    const config: marisa.Config = .default;
    const allocator = init.arena.allocator();
    defer init.arena.deinit();
    var trie: marisa.Trie = try .init(allocator, &keys, config);
    std.debug.print("{}\n", .{trie.numTries()});
}

test "simple test" {
    const gpa = std.testing.allocator;
    var list: std.ArrayList(i32) = .empty;
    defer list.deinit(gpa); // Try commenting this out and see if zig detects the memory leak!
    try list.append(gpa, 42);
    try std.testing.expectEqual(@as(i32, 42), list.pop());
}
