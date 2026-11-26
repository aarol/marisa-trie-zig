const std = @import("std");
const Io = std.Io;

const marisa = @import("marisa");

const Command = enum {
    build,
    lookup,
};

const BuildArgs = struct {
    keyset: []const u8 = "",
    output_file: []const u8 = "",
    num_tries: u8 = 0,
    label_order: marisa.NodeOrder = .weight_order,
};

const LookupArgs = struct {
    input_file: []const u8 = "",
    search_word: []const u8 = "",
};

const CmdArgs = union(Command) {
    build: BuildArgs,
    lookup: LookupArgs,
};

pub fn main(init: std.process.Init) !void {
    const command = parse_args(init.minimal.args) catch |err| switch (err) {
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
            try lookup(init.io, init.gpa, l.input_file, l.search_word);
        },
    }
}

fn parse_args(args: std.process.Args) !CmdArgs {
    const eql = std.mem.eql;

    var args_iter = args.iterate();
    _ = args_iter.skip();

    const cmd = args_iter.next() orelse return error.InvalidCommand;
    const command = try (std.meta.stringToEnum(Command, cmd) orelse error.InvalidCommand);

    return switch (command) {
        .build => {
            var b: BuildArgs = .{};
            while (args_iter.next()) |arg| {
                if (eql(u8, "--num-tries", arg)) {
                    const num_arg = try (args_iter.next() orelse error.MissingArgument);
                    b.num_tries = try std.fmt.parseInt(u8, num_arg, 10);
                } else if (eql(u8, "--label-order", arg)) {
                    b.label_order = .label_order;
                } else if (eql(u8, "--weight-order", arg)) {
                    b.label_order = .weight_order;
                } else if (b.keyset.len == 0) {
                    b.keyset = arg;
                } else if (b.output_file.len == 0) {
                    b.output_file = arg;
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
                    l.input_file = arg;
                } else if (l.search_word.len == 0) {
                    l.search_word = arg;
                }
            }
            return .{ .lookup = l };
        },
    };
}

fn lookup(io: std.Io, gpa: std.mem.Allocator, filename: []const u8, search_word: []const u8) !void {
    const file = try std.Io.Dir.cwd().openFile(io, filename, .{});

    var mapper = try marisa.Mapper.fromFile(io, file);
    var trie = try marisa.Trie.map(gpa, &mapper);
    defer trie.deinit(gpa);

    var agent: marisa.Agent = .{};
    agent.query.str = search_word;
    var state: marisa.State = .init(gpa);
    defer state.deinit();
    agent.state = &state;

    const found = try trie.lookup(&agent);
    if (found) {
        std.debug.print("Found!\n", .{});
    } else {
        std.debug.print("Not found\n", .{});
    }

    trie.sizeReport();
}

fn build(io: std.Io, gpa: std.mem.Allocator, args: BuildArgs) !void {
    var keys = std.ArrayList(marisa.Key).empty;
    defer keys.deinit(gpa);

    const input = try std.Io.Dir.cwd().readFileAlloc(io, args.keyset, gpa, .unlimited);
    defer gpa.free(input);

    var lines = std.mem.splitScalar(u8, input, '\n');

    // var iters: usize = 0;
    while (lines.next()) |line| {
        // if (iters > 1000) break;
        // iters += 1;
        try keys.append(gpa, .{ .str = line });
    }

    const config: marisa.Config = .{ .num_tries = 3 };
    var trie: marisa.Trie = try .init(gpa, keys.items, config);
    defer trie.deinit(gpa);

    const file = try std.Io.Dir.cwd().createFile(io, args.output_file, .{});
    defer file.close(io);

    var buf: [4096]u8 = undefined;
    var writer = file.writer(io, &buf);

    try trie.save(&writer.interface);
    try writer.flush();
}
