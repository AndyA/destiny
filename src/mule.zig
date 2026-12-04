const std = @import("std");
const Io = std.Io;
const print = std.debug.print;
const assert = std.debug.assert;

const UTC = @import("destiny/UTC.zig");

pub fn Optional(comptime T: type) type {
    const info = @typeInfo(T).@"struct";
    return blk: {
        var field_types: []const type = &.{};
        var field_attrs: []const std.lang.Type.Struct.FieldAttributes = &.{};

        for (info.field_types) |FT| {
            const OPT = if (@typeInfo(FT) == .optional) FT else ?FT;
            field_types = field_types ++ .{OPT};
            const default: OPT = null;
            const attr: std.lang.Type.Struct.FieldAttributes = .{ .default_value_ptr = &default };
            field_attrs = field_attrs ++ .{attr};
        }
        break :blk @Struct(info.layout, null, info.field_names, field_types, field_attrs);
    };
}
pub const ActorConfig = struct {
    mbox_size: usize = 5,
};

/// Provides the mailbox and message queueing for an actor implementation
pub fn Actor(comptime config: ActorConfig, comptime Worker: type) type {
    return struct {
        const Self = @This();
        pub const Message = Worker.Message;
        pub const Context = Worker.Context;
        pub const Error = Worker.Error;

        mbox: [config.mbox_size]Message = undefined,
        mbox_head: usize = 0,
        mbox_used: usize = 0,
        worker: Worker,

        pub fn init(ctx: Context) Self {
            return .{ .worker = .init(ctx) };
        }

        fn schedule(self: *Self) void {
            _ = self;
            print("schedule!\n", .{});
        }

        pub fn hasMail(self: Self) bool {
            return self.mbox_used != 0;
        }

        pub fn post(self: *Self, message: Message) void {
            assert(self.mbox_used < config.mbox_size);
            var pos = self.mbox_head + self.mbox_used;
            if (pos >= config.mbox_size)
                pos -= config.mbox_size;
            self.mbox[pos] = message;
            self.mbox_used += 1;
            if (self.mbox_used == 1) self.schedule();
        }

        pub fn poll(self: *Self) Worker.Error!void {
            if (self.mbox_used != 0) {
                defer {
                    self.mbox_head += 1;
                    if (self.mbox_head == config.mbox_size)
                        self.mbox_head = 0;
                    self.mbox_used -= 1;
                }
                try self.worker.onMessage(self.mbox[self.mbox_head]);
                if (self.hasMail()) self.schedule();
            }
        }
    };
}

pub const SomeActor = Actor(.{}, struct {
    const Self = @This();
    pub const Message = struct { id: u64 = 0 };
    pub const Error = error{Nop};
    pub const Context = struct {};

    pub fn init(_: Context) Self {
        return .{};
    }

    pub fn onMessage(self: *Self, message: Message) Error!void {
        _ = self;
        print("SomeActor onMessage: {any}\n", .{message});
    }
});

pub const OtherActor = Actor(.{}, struct {
    const Self = @This();
    pub const Message = struct { id: u64 = 0 };
    pub const Error = error{Nop};
    pub const Context = struct {
        some: *SomeActor,
    };

    pub fn init(_: Context) Self {
        return .{};
    }

    pub fn onMessage(self: *Self, message: Message) Error!void {
        _ = self;
        print("OtherActor onMessage: {any}\n", .{message});
    }
});

pub fn Runtime(comptime ActorTypes: type) type {
    const info = switch (@typeInfo(ActorTypes)) {
        else => @compileError("ActorTypes must be a struct"),
        .@"struct" => |s| s,
    };

    const infra = blk: {
        var field_types: []const type = &.{};
        var field_attrs: []const std.lang.Type.Struct.FieldAttributes = &.{};
        for (info.field_types) |FT| {
            const default: ?FT = null;
            const attr: std.lang.Type.Struct.FieldAttributes = .{ .default_value_ptr = &default };
            field_types = field_types ++ .{?FT};
            field_attrs = field_attrs ++ .{attr};
        }
        break :blk .{
            .Actors = @Struct(.auto, null, info.field_names, field_types, field_attrs),
        };
    };

    return struct {
        const Self = @This();

        actors: infra.Actors = .{},

        fn ActorType(comptime actor: @EnumLiteral()) type {
            return @FieldType(ActorTypes, @tagName(actor));
        }

        fn getActorByName(self: *Self, comptime actor: []const u8) *@FieldType(ActorTypes, actor) {
            if (@field(self.actors, actor) != null)
                return &(@field(self.actors, actor)).?;
            const A = @FieldType(ActorTypes, actor);
            var ctx: A.Context = undefined;
            const ctx_info = @typeInfo(A.Context).@"struct";
            inline for (ctx_info.field_names) |name| {
                @field(ctx, name) = self.getActorByName(name);
            }
            @field(self.actors, actor) = .init(ctx);
            return &(@field(self.actors, actor)).?;
        }

        pub fn getActor(self: *Self, comptime actor: @EnumLiteral()) *ActorType(actor) {
            return self.getActorByName(@tagName(actor));
        }
    };
}

const App = Runtime(struct {
    some: SomeActor,
    other: OtherActor,
});

const Record = struct { lo: u32, hi: u32 };
const MaybeRecord = Optional(Record);

pub fn main(_: std.process.Init) !void {
    var app: App = .{};
    var actor = app.getActor(.other);
    actor.post(.{ .id = 1 });
    actor.post(.{ .id = 2 });
    while (actor.hasMail())
        try actor.poll();
}

test {
    std.testing.refAllDecls(@This());
}
