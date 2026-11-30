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
    num_tries: u8 = 0,
    node_order: marisa.NodeOrder = .weight_order,
};

const LookupArgs = struct {
    input_file: []const u8 = "",
    search_word: []const u8 = "",
};

const ReverseLookupArgs = struct {
    input_file: []const u8 = "",
    id: usize = 0,
};

const CommonPrefixSearch = struct {
    input_file: []const u8 = "",
    num_results: usize = 10,
};
const PredictiveSearch = struct {
    input_file: []const u8 = "",
    num_results: usize = 10,
};

const CmdArgs = union(Command) {
    build: BuildArgs,
    lookup: LookupArgs,
    @"reverse-lookup": ReverseLookupArgs,
    @"common-prefix-search": CommonPrefixSearch,
    @"predictive-search": PredictiveSearch,
};

pub fn main(init: std.process.Init) !void {
    const command = parse_args(init.arena.allocator(), init.minimal.args) catch |err| switch (err) {
        error.InvalidCommand => {
            @panic("Available commands: build, lookup");
        },
        else => {
            std.debug.panic("Failed to parse args: {}", .{err});
        },
    };

    switch (command) {
        .build => |b| {
            try build(init.io, init.gpa, b);
        },
        .lookup => |l| {
            try lookup(init.io, init.gpa, l);
        },
        .@"reverse-lookup" => |r| {
            try reverseLookup(init.io, init.gpa, r);
        },
        .@"common-prefix-search" => |p| {
            try commonPrefixSearch(init.io, init.gpa, p);
        },
        .@"predictive-search" => |p| {
            try predictiveSearch(init.io, init.gpa, p);
        },
    }
}

// parse_args will allocate some argument strings to the provided arena
fn parse_args(arena: std.mem.Allocator, args: std.process.Args) !CmdArgs {
    const eql = std.mem.eql;

    var args_iter = try args.iterateAllocator(arena);
    defer args_iter.deinit();

    _ = args_iter.skip();

    const cmd = args_iter.next() orelse return error.InvalidCommand;
    const command = try (std.meta.stringToEnum(Command, cmd) orelse error.InvalidCommand);

    return switch (command) {
        .build => {
            var b: BuildArgs = .{};
            while (args_iter.next()) |arg| {
                std.debug.print("arg: {s}\n", .{arg});
                if (eql(u8, "--num-tries", arg)) {
                    const num_arg = try (args_iter.next() orelse error.MissingArgument);
                    b.num_tries = try std.fmt.parseInt(u8, num_arg, 10);
                } else if (eql(u8, "--label-order", arg)) {
                    b.node_order = .label_order;
                } else if (eql(u8, "--weight-order", arg)) {
                    b.node_order = .weight_order;
                } else if (b.keyset.len == 0) {
                    b.keyset = try arena.dupe(u8, arg);
                } else if (b.output_file.len == 0) {
                    b.output_file = try arena.dupe(u8, arg);
                } else {
                    return error.TooManyArguments;
                }
            }
            return .{ .build = b };
        },
        .lookup => {
            var l: LookupArgs = .{};
            while (args_iter.next()) |arg| {
                if (l.input_file.len == 0) {
                    l.input_file = try arena.dupe(u8, arg);
                } else if (l.search_word.len == 0) {
                    l.search_word = try arena.dupe(u8, arg);
                }
            }
            return .{ .lookup = l };
        },
        .@"reverse-lookup" => {
            var r: ReverseLookupArgs = .{};
            while (args_iter.next()) |arg| {
                if (r.input_file.len == 0) {
                    r.input_file = try arena.dupe(u8, arg);
                } else if (r.id == 0) {
                    r.id = try std.fmt.parseInt(usize, arg, 10);
                }
            }
            return .{ .@"reverse-lookup" = r };
        },
        .@"common-prefix-search" => {
            var p: CommonPrefixSearch = .{};
            while (args_iter.next()) |arg| {
                if (eql(u8, "--max-num-results", arg)) {
                    const num_arg = try (args_iter.next() orelse error.MissingArgument);
                    p.num_results = try std.fmt.parseInt(usize, num_arg, 10);
                } else if (p.input_file.len == 0) {
                    p.input_file = try arena.dupe(u8, arg);
                }
            }
            return .{ .@"common-prefix-search" = p };
        },
        .@"predictive-search" => {
            var p: PredictiveSearch = .{};
            while (args_iter.next()) |arg| {
                if (eql(u8, "--max-num-results", arg)) {
                    const num_arg = try (args_iter.next() orelse error.MissingArgument);
                    p.num_results = try std.fmt.parseInt(usize, num_arg, 10);
                } else if (p.input_file.len == 0) {
                    p.input_file = try arena.dupe(u8, arg);
                }
            }
            return .{ .@"predictive-search" = p };
        },
    };
}

fn loadFile(io: std.Io, gpa: std.mem.Allocator, filename: []const u8) !marisa.Trie {
    const file = try std.Io.Dir.cwd().openFile(io, filename, .{});

    var mapper = try marisa.Mapper.fromFile(io, file);
    return marisa.Trie.map(gpa, &mapper);
}

fn lookup(io: std.Io, gpa: std.mem.Allocator, args: LookupArgs) !void {
    var trie = try loadFile(io, gpa, args.input_file);
    defer trie.deinit(gpa);

    if (trie.lookup(args.search_word)) |id| {
        std.debug.print("Found! ID:{}\n", .{id});
    } else {
        std.debug.print("Not found\n", .{});
    }
}
fn reverseLookup(io: std.Io, gpa: std.mem.Allocator, args: ReverseLookupArgs) !void {
    var trie = try loadFile(io, gpa, args.input_file);
    defer trie.deinit(gpa);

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
    var trie: marisa.Trie = try .init(gpa, keys.items, config);
    defer trie.deinit(gpa);

    const file = try std.Io.Dir.cwd().createFile(io, args.output_file, .{});
    defer file.close(io);

    var buf: [4096]u8 = undefined;
    var writer = file.writer(io, &buf);

    try trie.save(&writer.interface);
    try writer.flush();
}

fn commonPrefixSearch(io: std.Io, gpa: std.mem.Allocator, args: CommonPrefixSearch) !void {
    var trie = try loadFile(io, gpa, args.input_file);
    defer trie.deinit(gpa);

    var stdin = std.Io.File.stdin();
    var buf: [1024]u8 = undefined;
    var file_reader = stdin.reader(io, &buf);
    var reader = &file_reader.interface;

    std.debug.print("Ready to accept input\n", .{});

    while (try reader.takeDelimiter('\n')) |line| {
        var iter = trie.commonPrefixSearch(line);

        for (0..args.num_results) |i| {
            const key = iter.next() orelse {
                if (i == 0) {
                    std.debug.print("Not found\n", .{});
                }
                break;
            };
            std.debug.print("{s}\n", .{key.str});
        }
    }
}

fn predictiveSearch(io: std.Io, gpa: std.mem.Allocator, args: PredictiveSearch) !void {
    var trie = try loadFile(io, gpa, args.input_file);
    defer trie.deinit(gpa);

    var stdin = std.Io.File.stdin();
    var buf: [1024]u8 = undefined;
    var file_reader = stdin.reader(io, &buf);
    var reader = &file_reader.interface;

    std.debug.print("Ready to accept input\n", .{});

    while (try reader.takeDelimiter('\n')) |line| {
        var iter = trie.predictiveSearch(gpa, line);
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
