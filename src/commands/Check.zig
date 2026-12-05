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
    var manifests: std.ArrayListUnmanaged(Manifest) = .empty;
    defer {
        for (manifests.items) |*manifest|
            manifest.deinit();
        manifests.deinit(self.allocator);
    }

    const args = self.args.kind.args;

    for (args.dir) |root| {
        const openOptions: Io.Dir.OpenOptions = .{
            .follow_symlinks = false,
        };
        std.log.info("Checking {s}", .{root});
        const dir: Io.Dir = blk: {
            if (std.fs.path.isAbsolute(root))
                break :blk try Io.Dir.openDirAbsolute(self.io, root, openOptions);
            break :blk try Io.Dir.cwd().openDir(self.io, root, openOptions);
        };
        defer dir.close(self.io);

        var manifest: Manifest = .init(self.allocator, self.pathnames);

        std.log.info("Reading {s}/" ++ K.MANIFEST, .{root});
        try manifest.load(self.io, dir, K.MANIFEST);
        try manifests.append(self.allocator, manifest);
    }

    for (args.dir, manifests.items) |root, *manifest| {
        std.log.info("Checking {s}/" ++ K.MANIFEST, .{root});

        {
            const index = try manifest.pathIndex();
            var iter = index.index.iterator();
            var count: usize = 0;
            while (iter.next()) |item| {
                const handle = item.key_ptr.*;
                const object = manifest.get(item.value_ptr.*);
                if (handle != object.path) {
                    std.log.err("Bad path handle", .{});
                    return;
                }
                count += 1;
            }
            std.log.info("  {d:>10} pathnames", .{count});
        }

        {
            const index = try manifest.iNodeIndex();
            var iter = index.index.iterator();
            var count: usize = 0;
            while (iter.next()) |item| {
                const inode = item.key_ptr.*;
                var obj_iter = try manifest.iNodeIter(inode);
                while (obj_iter.next()) |object| {
                    if (object.inode != inode) {
                        std.log.err("Bad inode", .{});
                        return;
                    }
                }
                count += 1;
            }
            std.log.info("  {d:>10} inodes", .{count});
        }

        {
            const index = try manifest.hashIndex();
            var iter = index.index.iterator();
            var count: usize = 0;
            while (iter.next()) |item| {
                const hash = item.key_ptr.*;
                var obj_iter = try manifest.hashIter(hash);
                while (obj_iter.next()) |object| {
                    if (object.hash != hash) {
                        std.log.err("Bad hash", .{});
                        return;
                    }
                }
                count += 1;
            }
            std.log.info("  {d:>10} hashes", .{count});
        }
    }
}

const help_short = "Load MANIFESTs and check indexes.";

pub const command: cli.Command = .{
    .name = .check,
    .help = help_short ++
        \\
        \\
        \\When multiple directories are specified, process them all at once.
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
