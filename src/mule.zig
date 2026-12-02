const std = @import("std");
const Io = std.Io;
const print = std.debug.print;
const assert = std.debug.assert;

const UTC = @import("destiny/UTC.zig");

pub fn main(init: std.process.Init) !void {
    const utc: UTC = .fromTimestamp(Io.Timestamp.now(init.io, .real));
    print("{f}\n", .{utc});
    print("{f}\n", .{utc.strftime("%Y-%m-%d %H:%M:%S")});
    print("{f}\n", .{utc.strftime("Now it's %Y-%m-%d (epoch: %s)")});
}

test {
    std.testing.refAllDecls(@This());
}
