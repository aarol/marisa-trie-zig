const std = @import("std");
const marisa = @import("marisa");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    var keys = [_]marisa.Key{
        .{ .str = "Apple" },
        .{ .str = "apply" },
        .{ .str = "tomato" },
    };

    var trie: marisa.Trie = try .build(gpa, &keys, marisa.Config{});
    defer trie.deinit(gpa);

    const id: ?usize = trie.lookup("tomato", false);
    // Trie.build assigns an ID to each key
    std.debug.assert(id == keys[2].id);

    var iter = trie.predictiveSearch(gpa, "ap", true); // Case insensitive
    defer iter.deinit();

    var key: ?marisa.Key = try iter.next();
    std.debug.assert(std.mem.eql(u8, key.?.str, "Apple"));
    key = try iter.next();
    std.debug.assert(std.mem.eql(u8, key.?.str, "apply"));
}
