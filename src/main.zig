const std = @import("std");
const Io = std.Io;

const marisa = @import("marisa");

const Command = enum {
    build,
    lookup,
    @"reverse-lookup",
    @"common-prefix-search",
    @"predictive-search",
};

const BuildArgs = struct {
    keyset: []const u8 = "",
    output_file: []const u8 = "",
    num_tries: u8 = 3,
    node_order: marisa.NodeOrder = .weight_order,
};

const LookupArgs = struct {
    search_word: []const u8 = "",
};

const ReverseLookupArgs = struct {
    id: usize = 0,
};

const CommonPrefixSearch = struct {
    num_results: usize = 10,
};
const PredictiveSearch = struct {
    num_results: usize = 10,
};

const QueryArgs = struct {
    use_mmap: bool = true,
    input_file: []const u8 = "",
    op: union(enum) {
        lookup: LookupArgs,
        @"reverse-lookup": ReverseLookupArgs,
        @"common-prefix-search": CommonPrefixSearch,
        @"predictive-search": PredictiveSearch,
    },
};

const CmdArgs = union(enum) {
    build: BuildArgs,
    query: QueryArgs,
};

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;
    var args: std.hash_map.StringHashMap([]u8) = .init(gpa); // values allocatd by arena

    defer args.deinit();

    const command = parseArgs(init.arena.allocator(), init.minimal.args) catch |err| switch (err) {
        error.InvalidCommand => {
            @panic("Available commands: build, lookup, reverse-lookup, common-prefix-search, predictive-search");
        },
        else => {
            std.debug.panic("Failed to parse args: {}", .{err});
        },
    };

    switch (command) {
        .build => |b| {
            try build(io, gpa, b);
        },
        .query => |q| {
            const file = try std.Io.Dir.cwd().openFile(io, q.input_file, .{});
            defer file.close(io);

            if (q.use_mmap) {
                const stat = try file.stat(io);
                var mmap = try file.createMemoryMap(io, .{
                    .protection = .{ .read = true },
                    .len = @intCast(stat.size),
                });
                defer mmap.destroy(io);
                try mmap.read(io);
                var trie = try marisa.Trie.fromBytes(gpa, mmap.memory);
                defer trie.deinit(gpa);

                try doQuery(io, gpa, q, &trie);
            } else {
                var buf: [1024]u8 = undefined;
                var file_reader = file.reader(io, &buf);
                var trie = try marisa.Trie.fromReader(gpa, &file_reader.interface);
                defer trie.deinit(gpa);

                try doQuery(io, gpa, q, &trie);
            }
        },
    }
}

fn doQuery(io: std.Io, gpa: std.mem.Allocator, query: QueryArgs, trie: *const marisa.Trie) !void {
    switch (query.op) {
        .lookup => |l| {
            try lookup(trie, l);
        },
        .@"reverse-lookup" => |r| {
            try reverseLookup(gpa, trie, r);
        },
        .@"common-prefix-search" => |p| {
            try commonPrefixSearch(io, gpa, trie, p);
        },
        .@"predictive-search" => |p| {
            try predictiveSearch(io, gpa, trie, p);
        },
    }
}

// parseArgs will allocate some argument strings to the provided arena
fn parseArgs(arena: std.mem.Allocator, in_args: std.process.Args) error{ InvalidCommand, OutOfMemory, Unexpected }!CmdArgs {
    var args_iter = try in_args.iterateAllocator(arena);
    defer args_iter.deinit();

    _ = args_iter.skip();

    const cmd = args_iter.next() orelse return error.InvalidCommand;
    const command = try (std.meta.stringToEnum(Command, cmd) orelse error.InvalidCommand);

    return switch (command) {
        .build => {
            var args: BuildArgs = .{};
            while (args_iter.next()) |arg| {
                if (startsWith(arg, "--")) {
                    if (eql("--num-tries", arg)) {
                        const num_arg = args_iter.next() orelse @panic("Argument for --num-tries not provided");

                        args.num_tries = std.fmt.parseInt(u8, num_arg, 10) catch {
                            std.debug.panic("Invalid argument for --num-tries: {s}", .{arg});
                        };
                    } else if (eql("--label-order", arg)) {
                        args.node_order = .label_order;
                    } else if (eql("--weight-order", arg)) {
                        args.node_order = .weight_order;
                    } else {
                        std.debug.panic("Unexpected argument: {s}", .{arg});
                    }
                } else {
                    if (empty(args.keyset)) {
                        args.keyset = try arena.dupe(u8, arg);
                    } else if (empty(args.output_file)) {
                        args.output_file = try arena.dupe(u8, arg);
                    } else {
                        std.debug.panic("Unexpected positional argument: {s}", .{arg});
                    }
                }
            }
            if (empty(args.keyset)) @panic("Missing argument for keyset");
            if (empty(args.output_file)) @panic("Missing argument for output file");
            return .{ .build = args };
        },
        .lookup => {
            var use_mmap = true;
            var input_file: []const u8 = "";
            var args: LookupArgs = .{};
            while (args_iter.next()) |arg| {
                if (startsWith(arg, "--")) {
                    if (eql(arg, "--no-mmap")) {
                        use_mmap = false;
                    } else {
                        std.debug.panic("Unexpected argument: {s}", .{arg});
                    }
                } else {
                    if (empty(input_file)) {
                        input_file = try arena.dupe(u8, arg);
                    } else if (empty(args.search_word)) {
                        args.search_word = try arena.dupe(u8, arg);
                    } else {
                        std.debug.panic("Unexpected positional argument: {s}", .{arg});
                    }
                }
            }

            if (empty(input_file)) @panic("Missing argument for input file");
            if (empty(args.search_word)) @panic("Missing argument for search word");

            return .{ .query = .{ .use_mmap = use_mmap, .input_file = input_file, .op = .{ .lookup = args } } };
        },
        .@"reverse-lookup" => {
            var use_mmap = true;
            var input_file: []const u8 = "";
            var args: ReverseLookupArgs = .{};
            var id: ?usize = null;

            while (args_iter.next()) |arg| {
                if (startsWith(arg, "--")) {
                    if (eql(arg, "--no-mmap")) {
                        use_mmap = false;
                    } else {
                        std.debug.panic("Unexpected argument: {s}", .{arg});
                    }
                } else {
                    if (empty(input_file)) {
                        input_file = try arena.dupe(u8, arg);
                    } else if (id == null) {
                        id = std.fmt.parseInt(usize, arg, 10) catch {
                            std.debug.panic("Invalid argument for id: {s}", .{arg});
                        };
                    }
                }
            }
            if (empty(input_file)) @panic("Missing argument for input file");
            args.id = id orelse @panic("Missing argument for id");

            return .{ .query = .{ .use_mmap = use_mmap, .input_file = input_file, .op = .{ .@"reverse-lookup" = args } } };
        },
        .@"common-prefix-search" => {
            var use_mmap = true;
            var input_file: []const u8 = "";
            var args: CommonPrefixSearch = .{};
            while (args_iter.next()) |arg| {
                if (startsWith(arg, "--")) {
                    if (eql(arg, "--no-mmap")) {
                        use_mmap = false;
                    } else if (eql(arg, "--max-num-results")) {
                        const num_arg = args_iter.next() orelse @panic("Missing argument for --max-num-results");
                        args.num_results = std.fmt.parseInt(usize, num_arg, 10) catch {
                            std.debug.panic("Invalid argument for --max-num-results: {s}", .{num_arg});
                        };
                    } else {
                        std.debug.panic("Unexpected argument: {s}", .{arg});
                    }
                } else {
                    if (empty(input_file)) {
                        input_file = try arena.dupe(u8, arg);
                    } else {
                        std.debug.panic("Unexpected positional argument: {s}", .{arg});
                    }
                }
            }
            if (empty(input_file)) @panic("Missing argument for input file");

            return .{ .query = .{ .use_mmap = use_mmap, .input_file = input_file, .op = .{ .@"common-prefix-search" = args } } };
        },
        .@"predictive-search" => {
            var use_mmap = true;
            var input_file: []const u8 = "";
            var args: PredictiveSearch = .{};
            while (args_iter.next()) |arg| {
                if (startsWith(arg, "--")) {
                    if (eql(arg, "--no-mmap")) {
                        use_mmap = false;
                    } else if (eql(arg, "--max-num-results")) {
                        const num_arg = args_iter.next() orelse @panic("Missing argument for --max-num-results");
                        args.num_results = std.fmt.parseInt(usize, num_arg, 10) catch {
                            std.debug.panic("Invalid argument for --max-num-results: {s}", .{num_arg});
                        };
                    } else {
                        std.debug.panic("Unexpected argument: {s}", .{arg});
                    }
                } else {
                    if (empty(input_file)) {
                        input_file = try arena.dupe(u8, arg);
                    } else {
                        std.debug.panic("Unexpected positional argument: {s}", .{arg});
                    }
                }
            }
            if (empty(input_file)) @panic("Missing argument for input file");

            return .{ .query = .{ .use_mmap = use_mmap, .input_file = input_file, .op = .{ .@"predictive-search" = args } } };
        },
    };
}

fn lookup(trie: *const marisa.Trie, args: LookupArgs) !void {
    if (trie.lookup(args.search_word, false)) |id| {
        std.debug.print("Found! ID:{}\n", .{id});
    } else {
        std.debug.print("Not found\n", .{});
    }
}
fn reverseLookup(gpa: std.mem.Allocator, trie: *const marisa.Trie, args: ReverseLookupArgs) !void {
    if (try trie.reverseLookup(gpa, args.id)) |key| {
        std.debug.print("Found! Key: {s}\n", .{key});
        gpa.free(key);
    } else {
        std.debug.print("Not found\n", .{});
    }
}

fn build(io: std.Io, gpa: std.mem.Allocator, args: BuildArgs) !void {
    var keys = std.ArrayList(marisa.Key).empty;
    defer keys.deinit(gpa);

    const input = std.Io.Dir.cwd().readFileAlloc(io, args.keyset, gpa, .unlimited) catch |err| {
        std.debug.print("Failed to open file {s}: {}\n", .{ args.keyset, err });
        return;
    };
    defer gpa.free(input);

    var lines = std.mem.splitScalar(u8, input, '\n');

    // var iters: usize = 0;
    while (lines.next()) |line| {
        // if (iters > 1000) break;
        // iters += 1;
        try keys.append(gpa, .{ .str = line });
    }

    const config: marisa.Config = .{ .num_tries = args.num_tries, .node_order = args.node_order };
    var trie: marisa.Trie = try .build(gpa, keys.items, config);
    defer trie.deinit(gpa);

    const file = try std.Io.Dir.cwd().createFile(io, args.output_file, .{});
    defer file.close(io);

    var buf: [4096]u8 = undefined;
    var writer = file.writer(io, &buf);

    try trie.save(&writer.interface);
    try writer.flush();
}

fn commonPrefixSearch(io: std.Io, gpa: std.mem.Allocator, trie: *const marisa.Trie, args: CommonPrefixSearch) !void {
    var stdin = std.Io.File.stdin();
    var buf: [1024]u8 = undefined;
    var file_reader = stdin.reader(io, &buf);
    var reader = &file_reader.interface;

    std.debug.print("Ready to accept input\n", .{});

    while (try reader.takeDelimiter('\n')) |line| {
        var iter = trie.commonPrefixSearch(gpa, line, false);
        defer iter.deinit();

        for (0..args.num_results) |i| {
            const key = try iter.next() orelse {
                if (i == 0) {
                    std.debug.print("Not found\n", .{});
                }
                break;
            };
            std.debug.print("{s}\n", .{key.str});
        }
    }
}

fn predictiveSearch(io: std.Io, gpa: std.mem.Allocator, trie: *const marisa.Trie, args: PredictiveSearch) !void {
    var stdin = std.Io.File.stdin();
    var buf: [1024]u8 = undefined;
    var file_reader = stdin.reader(io, &buf);
    var reader = &file_reader.interface;

    std.debug.print("Ready to accept input\n", .{});

    while (try reader.takeDelimiter('\n')) |line| {
        var iter = trie.predictiveSearch(gpa, line, true);
        defer iter.deinit();

        for (0..args.num_results) |i| {
            const key = try iter.next() orelse {
                if (i == 0) {
                    std.debug.print("Not found\n", .{});
                }
                break;
            };
            std.debug.print("{s}\n", .{key.str});
        }
    }
}

// Utility functions for parseArgs
fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

fn startsWith(haystack: []const u8, needle: []const u8) bool {
    return std.mem.startsWith(u8, haystack, needle);
}

fn empty(str: []const u8) bool {
    return str.len == 0;
}
