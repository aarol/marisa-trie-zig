# A MARISA trie library in Zig

This is a rewrite of the [marisa-trie](https://github.com/s-yata/marisa-trie) C++ library in Zig.

It has the same functionality as the original library but with a more idiomatic Zig API. It uses standard Zig
APIs for IO and the `std.mem.Allocator` interface to give the caller control over memory allocation.

```zig

```

### TODO

- Better error handling and tests
- Builder API? To avoid having to pass the whole item slice at once
  - Assumes alphabetically sorted already
  - Doesn't work with weight order
- Size comparisons
- Tail end flags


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

## AI usage

AI was not used in writing any of the code. All of the code in this repository was written by me.

I have used AI for finding bugs and figuring out how the original marisa-trie C++ library works.
