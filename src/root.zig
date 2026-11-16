//! By convention, root.zig is the root source file when making a package.
const std = @import("std");
const trie = @import("marisa_trie.zig");
const Io = std.Io;

pub const Trie = trie.MarisaTrie;
pub const Key = trie.Key;
pub const Config = trie.Config;
