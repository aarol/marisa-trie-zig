//! By convention, root.zig is the root source file when making a package.
const trie = @import("marisa_trie.zig");

pub const Trie = trie.MarisaTrie;
pub const Key = @import("key.zig").Key;
pub const Agent = @import("agent.zig").Agent;
pub const State = @import("agent.zig").State;
pub const Config = trie.Config;
pub const NodeOrder = trie.NodeOrder;
pub const Mapper = @import("mapper.zig").Mapper;

test {
    const std = @import("std");

    std.testing.refAllDecls(@import("marisa_trie.zig"));
    std.testing.refAllDecls(@import("flat_vector.zig"));
    std.testing.refAllDecls(@import("bit_vector.zig"));
}
