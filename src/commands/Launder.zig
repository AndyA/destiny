const std = @import("std");
const cli = @import("cli");

const Io = std.Io;
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const HashMapUnmanaged = std.hash_map.HashMapUnmanaged;

const K = @import("../destiny/constants.zig");
const Pathnames = @import("../destiny/Pathnames.zig");
const PathWriter = @import("../destiny/PathWriter.zig");
const Manifest = @import("../destiny/Manifest.zig");
const Object = @import("../destiny/Object.zig");

const Self = @This();
const Args = cli.Parsed(command);

allocator: Allocator,
io: Io,
pathnames: *Pathnames,
args: Args,

path_writer: PathWriter,

pub const Error = Manifest.AppendError ||
    Manifest.LoadError ||
    Manifest.SaveError ||
    PathWriter.Error ||
    Io.Dir.HardLinkError ||
    Io.Dir.DeleteFileError ||
    Io.Dir.RenameError;

pub fn init(allocator: Allocator, io: Io, pathnames: *Pathnames, args: Args) Self {
    return .{
        .allocator = allocator,
        .io = io,
        .pathnames = pathnames,
        .args = args,
        .path_writer = .init(allocator, pathnames),
    };
}

pub fn deinit(self: *Self) void {
    self.path_writer.deinit();
}

fn fmtPath(self: *Self, path: Pathnames.Handle) PathWriter.Fmt {
    return self.path_writer.fmt(path);
}

pub fn run(self: *Self) Error!void {
    const args = self.args.kind.args;

    for (args.dir) |root| {
        const openOptions: Io.Dir.OpenOptions = .{
            .follow_symlinks = false,
        };
        std.log.info("Laundering {s}", .{root});
        const dir: Io.Dir = blk: {
            if (std.fs.path.isAbsolute(root))
                break :blk try Io.Dir.openDirAbsolute(self.io, root, openOptions);
            break :blk try Io.Dir.cwd().openDir(self.io, root, openOptions);
        };
        defer dir.close(self.io);

        var manifest: Manifest = .init(self.allocator, self.pathnames);
        defer manifest.deinit();

        std.log.info("  Reading " ++ K.MANIFEST, .{});
        try manifest.load(self.io, dir, K.MANIFEST);
        std.log.info("  Writing MANIFEST.CHECK.json", .{});
        try manifest.save(self.io, dir, "MANIFEST.CHECK.json");
        std.log.info("  Laundered", .{});
    }
}

const help_short = "Copy " ++ K.MANIFEST ++ " to MANIFEST.CHECK.json.";

pub const command: cli.Command = .{
    .name = .launder,
    .help = help_short ++
        \\
        \\
        \\When multiple directories are specified, process each individually.
        \\
    ,
    .help_short = help_short,
    .positional_args = &.{.init(
        .dir,
        []const []const u8,
        .{
            .help = "Directory to operate on. May be specified more than once.",
            .count = .unlimited,
            .default_value = &.{"."},
        },
    )},
};

test {
    std.testing.refAllDecls(@This());
}
