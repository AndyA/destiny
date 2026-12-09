const std = @import("std");
const Io = std.Io;
const print = std.debug.print;
const assert = std.debug.assert;

pub fn main(_: std.process.Init) !void {}

test {
    std.testing.refAllDecls(@This());
}
