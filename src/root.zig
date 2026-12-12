const trie = @import("marisa_trie.zig");

pub const Trie = trie.MarisaTrie;
pub const Key = @import("agent.zig").Key;
pub const Config = trie.Config;
pub const NodeOrder = trie.NodeOrder;
pub const TailMode = @import("tail.zig").TailMode;
pub const BuildError = trie.BuildError;

test {
    const std = @import("std");

    std.testing.refAllDecls(@import("marisa_trie.zig"));
    std.testing.refAllDecls(@import("flat_vector.zig"));
    std.testing.refAllDecls(@import("bit_vector.zig"));
    std.testing.refAllDecls(@import("tail.zig"));
}
