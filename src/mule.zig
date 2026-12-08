const std = @import("std");
const Io = std.Io;
const print = std.debug.print;
const assert = std.debug.assert;

fn greeter(comptime greeting: []const u8) fn (self: anytype, who: []const u8) void {
    const shim = struct {
        pub fn greet(self: anytype, who: []const u8) void {
            print(greeting ++ " {s} from {d}\n", .{ who, self.id });
        }
    };
    return shim.greet;
}

const Cheers = struct {
    pub const sayHello = greeter("Cheers");
    id: u8,
};

const Hello = struct {
    pub const sayHello = greeter("Hello");
    id: u16,
};

const Howdy = struct {
    pub fn sayHello(_: @This(), who: []const u8) void {
        print("Howdy {s}\n", .{who});
    }
};

fn Greet(comptime greeting: []const u8) type {
    return struct {
        pub fn sayHello(_: @This(), who: []const u8) void {
            print(greeting ++ " {s}\n", .{who});
        }
    };
}

const Greetee = union(enum) {
    cheers: Cheers,
    hello: Hello,
    howdy: Howdy,
    welcome: Greet("Welcome"),
    goodbye: Greet("Goodbye"),

    pub fn sayHello(self: @This(), who: []const u8) void {
        switch (self) {
            inline else => |chum| chum.sayHello(who),
        }
    }
};

pub fn main(_: std.process.Init) !void {
    const cheers: Cheers = .{ .id = 123 };
    cheers.sayHello("you");
    const hello: Hello = .{ .id = 456 };
    hello.sayHello("me");

    const greetees: []const Greetee = &.{
        .{ .cheers = .{ .id = 99 } },
        .{ .hello = .{ .id = 9999 } },
        .{ .howdy = .{} },
        .{ .welcome = .{} },
        .{ .goodbye = .{} },
    };

    const names: []const []const u8 = &.{
        "Graham",
        "Mr Pizz!",
        "stranger",
        "friend",
        "Mr Chipps",
    };

    for (greetees, names) |greetee, name| {
        greetee.sayHello(name);
    }
}

test {
    std.testing.refAllDecls(@This());
}
