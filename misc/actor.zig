const std = @import("std");
const Io = std.Io;
const print = std.debug.print;
const assert = std.debug.assert;

// Messages are defined outside actors.
// An actor has
//   * a message type it can handle
//   * a list of actors it can send messages to (slots)
//   * (and additional per-slot data? e.g. keypad)
//
// A message may allow replies - which allow an actor to send a reply to
// another actor it wouldn't otherwise be able to send to.
//
// Warm calls: a sender gives the receiver permission to send replies whenever
// it wants to.
//
// Arrays of actors?

pub fn AllOptional(comptime T: type) type {
    const info = @typeInfo(T).@"struct";
    return blk: {
        var field_types: []const type = &.{};
        var field_attrs: []const std.lang.Type.Struct.FieldAttributes = &.{};

        for (info.field_types) |FT| {
            const Opt = if (@typeInfo(FT) == .optional) FT else ?FT;
            field_types = field_types ++ .{Opt};
            const default: Opt = null;
            const attr: std.lang.Type.Struct.FieldAttributes = .{ .default_value_ptr = &default };
            field_attrs = field_attrs ++ .{attr};
        }
        break :blk @Struct(info.layout, null, info.field_names, field_types, field_attrs);
    };
}

const Callback = fn (ctx: *anyopaque) anyerror!void;

const Scheduler = struct {
    const Self = @This();
    const Slot = struct {
        cb: *const Callback,
        ctx: *anyopaque,
    };

    slots: [10]Slot = undefined,
    head: usize = 0,
    used: usize = 0,

    pub fn schedule(self: *Self, cb: *const Callback, ctx: *anyopaque) void {
        var pos = self.head + self.used;
        if (pos > self.slots.len)
            pos -= self.slots.len;
        self.slots[pos] = .{ .cb = cb, .ctx = ctx };
        self.used += 1;
    }

    pub fn poll(self: *Self) anyerror!void {
        if (self.used != 0) {
            defer {
                self.head += 1;
                if (self.head == self.slots.len)
                    self.head = 0;
                self.used -= 1;
            }
            const slot = self.slots[self.head];
            try slot.cb(slot.ctx);
        }
    }
};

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
        scheduler: *Scheduler,

        pub fn init(scheduler: *Scheduler, ctx: Context) Self {
            return .{ .worker = .init(ctx), .scheduler = scheduler };
        }

        fn schedule(self: *Self) void {
            self.scheduler.schedule(poll, self);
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

        fn poll(ctx: *anyopaque) Worker.Error!void {
            var self: *Self = @ptrCast(@alignCast(ctx));
            if (self.mbox_used != 0) {
                defer {
                    self.mbox_head += 1;
                    if (self.mbox_head == config.mbox_size)
                        self.mbox_head = 0;
                    self.mbox_used -= 1;
                }
                try self.worker.onMessage(self.mbox[self.mbox_head]);
                if (self.mbox_used != 0) self.schedule();
            }
        }
    };
}

pub const One = Actor(.{}, struct {
    const Self = @This();
    pub const Message = struct { id: u64 = 0 };
    pub const Error = error{Nop};
    pub const Context = struct {};

    pub fn init(ctx: Context) Self {
        print("One init {any}\n", .{ctx});
        return .{};
    }

    pub fn onMessage(_: *Self, message: Message) Error!void {
        print("One onMessage: {any}\n", .{message});
    }
});

pub const Two = Actor(.{}, struct {
    const Self = @This();
    pub const Message = struct { id: u64 = 0, two: bool = true };
    pub const Error = error{Nop};
    pub const Context = struct {
        one: *One,
    };

    ctx: Context,

    pub fn init(ctx: Context) Self {
        print("Two init {any}\n", .{ctx});
        return .{ .ctx = ctx };
    }

    pub fn onMessage(self: *Self, message: Message) Error!void {
        print("Two onMessage: {any}\n", .{message});
        self.ctx.one.post(.{ .id = message.id + 7 });
    }
});

pub fn Runtime(comptime ActorTypes: type) type {
    return struct {
        const Self = @This();

        actors: AllOptional(ActorTypes) = .{},
        scheduler: Scheduler = .{},

        fn getActorByName(self: *Self, comptime actor: []const u8) *@FieldType(ActorTypes, actor) {
            if (@field(self.actors, actor) != null)
                return &(@field(self.actors, actor).?);
            const A = @FieldType(ActorTypes, actor);
            var ctx: A.Context = undefined;
            const ctx_info = @typeInfo(A.Context).@"struct";
            inline for (ctx_info.field_names) |name|
                @field(ctx, name) = self.getActorByName(name);
            @field(self.actors, actor) = .init(&self.scheduler, ctx);
            return &(@field(self.actors, actor).?);
        }

        fn ActorType(comptime actor: @EnumLiteral()) type {
            return @FieldType(ActorTypes, @tagName(actor));
        }

        pub fn getActor(self: *Self, comptime actor: @EnumLiteral()) *ActorType(actor) {
            return self.getActorByName(@tagName(actor));
        }

        pub fn run(self: *Self) anyerror!void {
            while (self.scheduler.used != 0)
                try self.scheduler.poll();
        }
    };
}

const App = Runtime(struct {
    one: One,
    two: Two,
});

pub fn main(_: std.process.Init) !void {
    var app: App = .{};
    var actor = app.getActor(.two);
    actor.post(.{ .id = 1 });
    actor.post(.{ .id = 2 });
    actor.post(.{ .id = 3 });
    try app.run();
}

test {
    std.testing.refAllDecls(@This());
}
