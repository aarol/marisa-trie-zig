//! By convention, root.zig is the root source file when making a package.
const std = @import("std");
const trie = @import("marisa_trie.zig");
const Io = std.Io;

pub const Trie = trie.MarisaTrie;
pub const Key = @import("key.zig").Key;
pub const Agent = @import("agent.zig").Agent;
pub const State = @import("agent.zig").State;
pub const Config = trie.Config;
pub const NodeOrder = trie.NodeOrder;
pub const Mapper = @import("mapper.zig").Mapper;
