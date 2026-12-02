const std = @import("std");
const Io = std.Io;
const print = std.debug.print;
const assert = std.debug.assert;

const FormatToken = union(enum) {
    conv: []const u8,
    literal: []const u8,
};

const TokenIter = struct {
    fmt: []const u8,

    pub fn next(self: *@This()) ?FormatToken {
        if (self.fmt.len == 0)
            return null;

        switch (self.fmt[0]) {
            '%' => {
                defer self.fmt = self.fmt[2..];
                return switch (self.fmt[1]) {
                    '%' => .{ .literal = "%" },
                    else => .{ .conv = self.fmt[1..2] },
                };
            },
            '{' => {
                defer self.fmt = self.fmt[1..];
                return .{ .literal = "{{" };
            },
            '}' => {
                defer self.fmt = self.fmt[1..];
                return .{ .literal = "}}" };
            },
            else => {
                const pos = std.mem.findAny(u8, self.fmt, "%{}") orelse self.fmt.len;
                defer self.fmt = self.fmt[pos..];
                return .{ .literal = self.fmt[0..pos] };
            },
        }
    }
};

const MacroIter = struct {
    stack: [2]TokenIter = undefined,
    sp: u2 = 0,

    pub fn init(fmt: []const u8) @This() {
        var self: @This() = .{};
        self.push(.{ .fmt = fmt });
        return self;
    }

    fn push(self: *@This(), ti: TokenIter) void {
        self.stack[self.sp] = ti;
        self.sp += 1;
    }

    pub fn next(self: *@This()) ?FormatToken {
        blk: while (self.sp > 0) {
            if (self.stack[self.sp - 1].next()) |tok| {
                switch (tok) {
                    .conv => |conv| {
                        if (@hasField(@TypeOf(FormatMacros), conv)) {
                            self.push(.{ .fmt = @field(FormatMacros, conv) });
                            continue :blk;
                        }
                    },
                    else => {},
                }
                return tok;
            }
            self.sp -= 1;
        }
        return null;
    }
};

const FormatSpec = .{
    .Y = .{ "{d:0>4}", u16 },
    .y = .{ "{d:0>2}", u7 },
    .m = .{ "{d:0>2}", u4 },
    .d = .{ "{d:0>2}", u5 },
    .H = .{ "{d:0>2}", u5 },
    .M = .{ "{d:0>2}", u6 },
    .S = .{ "{d:0>2}", u6 },
    .f = .{ "{d:0>6}", u20 },
    .s = .{ "{d}", i64 },
};

const FormatMacros = .{
    .F = "%Y-%m-%d",
    .T = "%H:%M:%S",
    .R = "%H:%M",
    .D = "%m/%d/%y",
    .n = "\n",
};

pub const showcase = blk: {
    var fmt: []const u8 = "";
    for (.{ FormatSpec, FormatMacros }) |spec| {
        for (@typeInfo(@TypeOf(spec)).@"struct".field_names) |name| {
            if (!std.mem.eql(u8, "n", name))
                fmt = fmt ++ "%%" ++ name ++ " = %" ++ name ++ "%n";
        }
    }
    break :blk fmt[0 .. fmt.len - 2];
};

const FormatFns = struct {
    pub fn Y(utc: Self) u16 {
        return utc.year;
    }
    pub fn y(utc: Self) u7 {
        return @intCast(utc.year % 100);
    }
    pub fn m(utc: Self) u4 {
        return utc.month;
    }
    pub fn d(utc: Self) u5 {
        return utc.day;
    }
    pub fn H(utc: Self) u5 {
        return utc.hour;
    }
    pub fn M(utc: Self) u6 {
        return utc.minute;
    }
    pub fn S(utc: Self) u6 {
        return utc.second;
    }
    pub fn f(utc: Self) u20 {
        return @intCast(utc.nanosecond / std.time.ns_per_us);
    }
    pub fn s(utc: Self) i64 {
        return utc.ts.toSeconds();
    }
};

pub fn Strftime(comptime fmt: []const u8) type {
    const spec = blk: {
        var print_fmt: []const u8 = "";
        var field_types: []const type = &.{};
        var field_convs: []const []const u8 = &.{};
        var iter: MacroIter = .init(fmt);
        while (iter.next()) |tok| {
            switch (tok) {
                .conv => |conv| {
                    if (!@hasField(@TypeOf(FormatSpec), conv))
                        @compileError("Unknown strftime format %" ++ conv ++ " in \"" ++ fmt ++ "\"");
                    print_fmt = print_fmt ++ @field(FormatSpec, conv).@"0";
                    field_types = field_types ++ .{@field(FormatSpec, conv).@"1"};
                    field_convs = field_convs ++ .{conv};
                },
                .literal => |lit| print_fmt = print_fmt ++ lit,
            }
        }
        break :blk .{
            .print_fmt = print_fmt,
            .Payload = @Tuple(field_types),
            .field_convs = field_convs,
        };
    };

    return struct {
        utc: Self,
        pub fn format(self: @This(), writer: *Io.Writer) Io.Writer.Error!void {
            var payload: spec.Payload = undefined;
            inline for (spec.field_convs, 0..) |field, i| {
                payload[i] = @field(FormatFns, field)(self.utc);
            }

            try writer.print(spec.print_fmt, payload);
        }
    };
}

const Self = @This();

ts: Io.Timestamp,
year: u16,
month: u4,
day: u5,
hour: u5,
minute: u6,
second: u6,
nanosecond: u30,

pub fn fromTimestamp(ts: Io.Timestamp) Self {
    const seconds = ts.toSeconds();
    const epoch_seconds: std.time.epoch.EpochSeconds = .{ .secs = @intCast(seconds) };
    const year_and_day: std.time.epoch.YearAndDay = epoch_seconds.getEpochDay().calculateYearDay();
    const month_and_day: std.time.epoch.MonthAndDay = year_and_day.calculateMonthDay();
    const day_seconds = epoch_seconds.getDaySeconds();

    return .{
        .ts = ts,
        .year = year_and_day.year,
        .month = month_and_day.month.numeric(),
        .day = month_and_day.day_index + 1,
        .hour = day_seconds.getHoursIntoDay(),
        .minute = day_seconds.getMinutesIntoHour(),
        .second = day_seconds.getSecondsIntoMinute(),
        .nanosecond = @intCast(ts.toNanoseconds() - seconds * std.time.ns_per_s),
    };
}

pub fn format(self: Self, writer: *Io.Writer) Io.Writer.Error!void {
    try self.strftime("%FT%T.%fZ").format(writer);
}

pub fn strftime(self: Self, comptime fmt: []const u8) Strftime(fmt) {
    return Strftime(fmt){ .utc = self };
}
