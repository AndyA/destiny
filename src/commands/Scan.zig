const std = @import("std");
const cli = @import("cli");

const Io = std.Io;
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const K = @import("../destiny/constants.zig");
const Interned = @import("../destiny/Interned.zig");
const Pathnames = @import("../destiny/Pathnames.zig");
const PathWriter = @import("../destiny/PathWriter.zig");
const Manifest = @import("../destiny/Manifest.zig");
const Object = @import("../destiny/Object.zig");
const fi = @import("../destiny/file_iterator.zig");
const Smoother = @import("../destiny/smoother.zig").Smoother;
const tools = @import("../destiny/tools.zig");

const Self = @This();
const Args = cli.Parsed(command);

const openOptions: Io.Dir.OpenOptions = .{
    .follow_symlinks = false,
    .iterate = true,
};

pub const Error = Manifest.AppendError ||
    Manifest.LoadError ||
    Manifest.SaveError ||
    fi.FileIteratorError ||
    Io.File.StatError ||
    Io.File.ReadStreamingError ||
    Io.Dir.DeleteFileError;

const Snapshotter = struct {
    const S = @This();
    last_time: std.Io.Timestamp,
    smoother: Smoother(@FieldType(std.Io.Timestamp, "nanoseconds"), 15, 1) = .empty,

    pub fn init(last_time: std.Io.Timestamp) S {
        return .{ .last_time = last_time };
    }

    pub fn maybeSnapshot(self: *S, io: Io, dir: Io.Dir, manifest: *Manifest) Error!void {
        const delay: Io.Duration = blk: {
            const base: Io.Duration = .fromSeconds(K.SNAPSHOT_SECONDS);
            if (self.smoother.current) |current| {
                if (current * K.MAX_SNAPSHOT_TIME_DENOMINATOR > base.nanoseconds)
                    break :blk .fromNanoseconds(current * K.MAX_SNAPSHOT_TIME_DENOMINATOR);
            }
            break :blk base;
        };
        const deadline = self.last_time.addDuration(delay);
        const start_time: std.Io.Timestamp = .now(io, .awake);
        if (start_time.nanoseconds >= deadline.nanoseconds) {
            try manifest.save(io, dir, K.SNAPSHOT);
            const end_time: std.Io.Timestamp = .now(io, .awake);
            _ = self.smoother.update(end_time.nanoseconds - start_time.nanoseconds);
            self.last_time = end_time;
        }
    }
};

allocator: Allocator,
io: Io,
pathnames: *Pathnames,
args: Args,

path_writer: PathWriter,
search: std.ArrayList(Manifest) = .empty,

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
    for (self.search.items) |*item|
        item.deinit();
    self.search.deinit(self.allocator);
    self.path_writer.deinit();
}

fn fmtPath(self: *Self, path: Pathnames.Handle) PathWriter.Fmt {
    return self.path_writer.fmt(path);
}

fn objectMatches(self: *const Self, object: Object, stat: Io.File.Stat) bool {
    const args = self.args.kind.args;
    return object.size == stat.size and
        (!args.perms or object.permissions == stat.permissions) and
        (!args.mtime or object.mtime.toMicroseconds() == stat.mtime.toMicroseconds());
}

fn matchInManifest(
    manifest: *Manifest,
    path: Pathnames.Handle,
    inode: Io.File.INode,
) Error!?Object {
    if (try manifest.findPathname(path)) |found|
        return found;
    if (try manifest.findINode(inode)) |found|
        return found;
    return null;
}

fn matchObject(self: *Self, path: Pathnames.Handle, stat: Io.File.Stat) Error!?Object {
    for (self.search.items) |*manifest| {
        if (try matchInManifest(manifest, path, stat.inode)) |found| {
            if (self.objectMatches(found, stat))
                return found;
        }
    }
    return null;
}

fn matchObjectNoEdits(self: *Self, path: Pathnames.Handle, inode: Io.File.INode) Error!?Object {
    for (self.search.items) |*manifest| {
        if (try matchInManifest(manifest, path, inode)) |found|
            return found;
    }
    return null;
}

fn createObject(self: *Self, manifest: *Manifest, item: fi.FileIteratorItem) Error!?Object {
    const args = self.args.kind.args;

    const quick_match = blk: {
        if (try manifest.findINode(item.entry.inode)) |found|
            break :blk found;
        if (!args.edits)
            if (try self.matchObjectNoEdits(item.entry.path, item.entry.inode)) |found|
                break :blk found;
        break :blk null;
    };

    if (quick_match) |q| {
        var object = q;
        object.path = item.entry.path;
        return object;
    }

    const name = self.pathnames.int.get(item.entry.name);
    const file = item.dir.openFile(self.io, name, .{ .mode = .read_only }) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    defer file.close(self.io);

    const stat = try file.stat(self.io);

    const hash = blk: {
        if (try self.matchObject(item.entry.path, stat)) |found|
            break :blk found.hash;

        const sha256 = try tools.sha256File(self.io, file);
        std.log.info("    {x:0>64} {f}", .{ sha256, self.fmtPath(item.entry.path) });

        break :blk sha256;
    };

    return .{
        .path = item.entry.path,
        .inode = item.entry.inode,
        .size = stat.size,
        .permissions = stat.permissions,
        .kind = item.entry.kind,
        .mtime = stat.mtime,
        .hash = hash,
    };
}

fn isManifest(name: []const u8) bool {
    return std.mem.startsWith(u8, name, "MANIFEST.") and
        std.mem.endsWith(u8, name, ".json");
}

pub fn shouldInclude(_: Self, _: fi.FileIteratorItem, name: []const u8) bool {
    if (name.len > 0 and name[0] == '.')
        return false;
    if (isManifest(name))
        return false;
    return true;
}

fn addToSearch(self: *Self, dir: Io.Dir, name: []const u8, root: Pathnames.Handle) Error!void {
    var manifest: Manifest = .init(self.allocator, self.pathnames);
    errdefer manifest.deinit();
    try manifest.loadBelow(self.io, dir, name, root);
    try self.search.append(self.allocator, manifest);
}

fn scanDir(self: *Self, manifest: *Manifest, dir: Io.Dir) Error!void {
    const args = self.args.kind.args;
    var iter: fi.FileIterator(Self, openOptions) = try .init(
        self.allocator,
        self.io,
        self.pathnames,
        dir,
        self.*,
        .{ .sorted = args.sort },
    );
    defer iter.deinit();

    var snapshotter: ?Snapshotter = if (args.snapshot)
        .init(.now(self.io, .awake))
    else
        null;

    while (try iter.next()) |item| {
        switch (item.entry.kind) {
            .file => {
                if (try self.createObject(manifest, item)) |object|
                    try manifest.append(object);
            },
            .directory => std.log.info("  Indexing {f}", .{self.fmtPath(item.entry.path)}),
            else => |kind| std.log.info(
                "  Skipping {s} {f}",
                .{ @tagName(kind), self.fmtPath(item.entry.path) },
            ),
        }
        if (snapshotter) |*snap|
            try snap.maybeSnapshot(self.io, dir, manifest);
    }
}

fn findNestedManifests(self: *Self, dir: Io.Dir) Error!void {
    const args = self.args.kind.args;
    const Context = struct {
        pub fn shouldInclude(_: @This(), _: fi.FileIteratorItem, name: []const u8) bool {
            if (name.len > 0 and name[0] == '.')
                return false;
            return true;
        }
    };

    var iter: fi.FileIterator(Context, openOptions) = try .init(
        self.allocator,
        self.io,
        self.pathnames,
        dir,
        .{},
        .{ .max_depth = args.@"search-depth" },
    );
    defer iter.deinit();

    while (try iter.next()) |item| {
        switch (item.entry.kind) {
            .file => {
                const elt: Pathnames.PathElement = self.pathnames.get(item.entry.path);
                const name = self.pathnames.int.get(elt.name);
                if (isManifest(name)) {
                    std.log.info("  Referencing {f}", .{self.fmtPath(item.entry.path)});
                    try self.addToSearch(item.dir, name, elt.parent);
                }
            },
            else => {},
        }
    }
}

fn scan(self: *Self, root: []const u8) Error!void {
    const dir: Io.Dir = blk: {
        if (std.fs.path.isAbsolute(root))
            break :blk try Io.Dir.openDirAbsolute(self.io, root, openOptions);
        break :blk try Io.Dir.cwd().openDir(self.io, root, openOptions);
    };
    defer dir.close(self.io);

    try self.findNestedManifests(dir);

    var manifest: Manifest = .init(self.allocator, self.pathnames);
    defer manifest.deinit();

    try self.scanDir(&manifest, dir);

    std.log.info("  Saving {s}", .{K.MANIFEST});
    try manifest.save(self.io, dir, K.MANIFEST);

    dir.deleteFile(self.io, K.SNAPSHOT) catch |err| switch (err) {
        error.FileNotFound => {},
        else => return err,
    };
}

pub fn run(self: *Self) Error!void {
    const args = self.args.kind.args;
    for (args.use) |use| {
        try self.addToSearch(Io.Dir.cwd(), use, Pathnames.ROOT);
    }
    for (args.dir) |root| {
        std.log.info("Scanning {s}", .{root});
        try self.scan(root);
    }
}

const help_short = "Create or update the " ++ K.MANIFEST ++ " in one or more directories.";

pub const command: cli.Command = .{
    .name = .scan,
    .help = help_short ++
        \\
        \\
        \\When multiple directories are specified, update each individually.
        \\
    ,
    .help_short = help_short,
    .positional_args = &.{.init(
        .dir,
        []const []const u8,
        .{
            .help = "Directory to scan. May be specified more than once.",
            .count = .unlimited,
            .default_value = &.{"."},
        },
    )},
    .named_args = &.{
        .init(.sort, bool, .{
            .help = "Sort the filenames.",
            .default_value = true,
        }),
        .init(.mtime, bool, .{
            .help = "Consider mtime when matching.",
            .default_value = true,
        }),
        .init(.perms, bool, .{
            .help = "Consider permissions when matching.",
            .default_value = true,
        }),
        .init(.edits, bool, .{
            .help = "Assume that individual files may have changed. " ++
                "--no-edits trusts filename and inode alone.",
            .default_value = true,
        }),
        .init(.use, []const []const u8, .{
            .help = "Additional place to look for matches.",
            .count = .unlimited,
            .default_value = &.{},
            .short = 'u',
        }),
        .init(.@"search-depth", usize, .{
            .help = "Max directory depth when searching for existing manifests.",
            .default_value = 1,
            .short = 'd',
        }),
        .init(.snapshot, bool, .{
            .help = "Snapshot progress every 10 seconds.",
            .default_value = true,
        }),
    },
};

test {
    std.testing.refAllDecls(@This());
}
