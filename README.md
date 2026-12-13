# A MARISA trie library in Zig

This is a port of the [marisa-trie](https://github.com/s-yata/marisa-trie) C++ library to Zig.

It has the same functionality as the original library but with a more idiomatic Zig API. It uses standard Zig
APIs for IO and the `std.mem.Allocator` interface to give the caller control over memory allocation.

## Basic usage

See [example.zig](./example/example.zig)

```zig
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
```

## Installation

```sh
zig fetch https://github.com/aarol/marisa-trie-zig/archive/<COMMIT>.tar.gz --save
```

This will add the dependency to your `build.zig.zon`.

Then, add the module in `build.zig`:

```diff
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

+   const opts = .{ .target = target, .optimize = optimize };
+   const marisa_mod = b.dependency("marisa_trie", opts).module("marisa");

    const exe = b.addExecutable(.{
        .name = "test",
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
+       .imports = &.{
+           .{ .name = "marisa", .module = marisa.module("marisa") },
+       },
    });
}
```

## Background

A trie / prefix tree is a search tree data structure which is used to store and retrieve strings.

From the root node, strings are stored in a way where prefixes are shared with other strings. For example, "Apple" and "Apply" share the same prefix of "Appl".

Tries support many useful operations:

* Lookup: check if a string exists in the trie and return its ID
* Reverse lookup: find a string from its ID
* Common prefix search: find every string which is a substring of the input string.
* Predictive search: find every string which begins with the input string.

The MARISA trie is a static and space-efficient trie data structure. More precisely it is a recursive [Patricia trie](https://en.wikipedia.org/wiki/Radix_tree) where some nodes are stored in an inner trie.
It is significantly more compact than other trie implementations because of its recursive nature.

### What is a trie used for?

Tries are useful when you have a large amount of strings that you want to operate on. Examples include autocomplete, spell checking and IP routing.

MARISA trie compresses strings extremely well. For example, the list of [all English wikipedia titles](https://en.wikipedia.org/wiki/Wikipedia:Database_download) in newline delimited form is 406 MB uncompressed. Compressing with `gzip` results in a 106 MB file (26.1% compression),
`zstd` gives 107 MB (26.4%), `marisa` gives 93 MB (22.9%).

This isn't an entirely fair comparison, because both gzip and zstd have higher compression levels that can beat `marisa`, but `marisa` has the unique property of being "zero-copy". This means that you can write the binary representation of the trie to a file, then later read (or `mmap`) that file and interpret those bytes as the trie without copying any data. 

For a concrete example, consider a list of sorted strings in a text file compressed with `gzip`. After decompressing the file, we can use a simple binary search to do any of the operations the trie supports. But if our uncompressed data is 406 MB in size, we have to first decompress the file anytime we want to do anything with it!

In contrast, with a MARISA trie, you have to load the binary representation, which is only 93 MB, and you can immediately perform queries on it without decompressing anything. If you're implementing a client-side autocomplete system, you don't want to hog up all of the user's RAM.

## Features

- Idiomatic Zig APIs using standard allocator and Io interfaces
- Case insensitive search
- Zero dependencies (other than a lazy dependency on [zbench](https://github.com/hendriknielaender/zBench) for internal benchmarking).

### Differences to C++ marisa-trie:

- Slightly smaller (~3 %) than C++ marisa due to a more compact Rank/Select structure (with a slight performance penalty)
- Slightly slower in general due to no extra cache structures to speeding lookups on common nodes
- Not binary compatible with tries created by C++ marisa

## TODO

- Binary versioning
- Size comparisons
- Caching?

## AI usage

AI was not used in writing any of the code. All of the code in this repository was written by me.

I have used AI for finding bugs and figuring out how the original marisa-trie C++ library works.

## License

Like [marisa-trie](https://github.com/s-yata/marisa-trie/), zig-marisa is licensed under BSD-2-Clause. All credit to Susumu Yata for the excellent prior work.
