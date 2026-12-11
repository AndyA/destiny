const std = @import("std");
const Io = std.Io;
const print = std.debug.print;
const assert = std.debug.assert;

const UTC = @This();

const Token = union(enum) {
    conv: []const u8,
    literal: []const u8,
};

const TokenIter = struct {
    fmt: []const u8,

    pub fn next(self: *@This()) ?Token {
        if (self.fmt.len == 0)
            return null;

        switch (self.fmt[0]) {
            '%' => {
                defer self.fmt = self.fmt[2..];
                return switch (self.fmt[1]) {
                    '%' => .{ .literal = "%" },
                    'n' => .{ .literal = "\n" },
                    else => .{ .conv = self.fmt[1..2] },
                };
            },
            '{', '}' => {
                defer self.fmt = self.fmt[1..];
                return .{ .literal = self.fmt[0..1] ++ self.fmt[0..1] };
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
    stack: [3]TokenIter = undefined,
    sp: u2 = 0,

    pub fn init(fmt: []const u8) @This() {
        var self: @This() = .{};
        self.push(fmt);
        return self;
    }

    fn push(self: *@This(), fmt: []const u8) void {
        self.stack[self.sp] = .{ .fmt = fmt };
        self.sp += 1;
    }

    pub fn next(self: *@This()) ?Token {
        blk: while (self.sp > 0) {
            if (self.stack[self.sp - 1].next()) |tok| {
                switch (tok) {
                    .conv => |conv| {
                        if (@hasField(@TypeOf(Macros), conv)) {
                            assert(!@hasField(@TypeOf(Conversions), conv)); // No shadowing
                            self.push(@field(Macros, conv));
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

fn Strftime(comptime fmt: []const u8) type {
    const spec = blk: {
        var print_fmt: []const u8 = "";
        var field_types: []const type = &.{};
        var field_convs: []const []const u8 = &.{};
        var iter: MacroIter = .init(fmt);
        while (iter.next()) |tok| {
            switch (tok) {
                .conv => |conv| {
                    if (!@hasField(@TypeOf(Conversions), conv))
                        @compileError("Unknown strftime format %" ++ conv ++ " in \"" ++ fmt ++ "\"");
                    const field = @field(Conversions, conv);
                    print_fmt = print_fmt ++ field[0];
                    const field_name = @tagName(field[1]);
                    const field_type = if (@hasField(UTC, field_name))
                        @FieldType(UTC, field_name)
                    else
                        @typeInfo(@TypeOf(@field(UTC, field_name))).@"fn".return_type.?;
                    field_types = field_types ++ .{field_type};
                    field_convs = field_convs ++ .{conv};
                },
                .literal => |lit| print_fmt = print_fmt ++ lit,
            }
        }
        break :blk .{
            .print_fmt = print_fmt,
            .Args = @Tuple(field_types),
            .field_convs = field_convs,
        };
    };

    return struct {
        utc: UTC,
        pub fn format(self: @This(), writer: *Io.Writer) Io.Writer.Error!void {
            var args: spec.Args = undefined;
            inline for (spec.field_convs, 0..) |conv, i| {
                const field_name = @tagName(@field(Conversions, conv)[1]);
                args[i] = if (@hasField(UTC, field_name))
                    @field(self.utc, field_name)
                else
                    @field(UTC, field_name)(self.utc);
            }

            try writer.print(spec.print_fmt, args);
        }
    };
}

ts: Io.Timestamp,
year: u16,
month: u4,
day: u5,
hour: u5,
minute: u6,
second: u6,
nanosecond: u30,

pub fn fromTimestamp(ts: Io.Timestamp) UTC {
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

pub fn format(self: UTC, writer: *Io.Writer) Io.Writer.Error!void {
    try self.strftime("%@").format(writer);
}

pub fn strftime(self: UTC, comptime fmt: []const u8) Strftime(fmt) {
    return Strftime(fmt){ .utc = self };
}

pub fn shortYear(self: UTC) u7 {
    return @intCast(self.year % 100);
}

pub fn microsecond(self: UTC) u20 {
    return @intCast(self.nanosecond / std.time.ns_per_us);
}

pub fn epochSecond(self: UTC) i64 {
    return self.ts.toSeconds();
}

pub const showcase = blk: {
    var fmt: []const u8 = "";
    for (.{ Conversions, Macros }) |spec| {
        for (@typeInfo(@TypeOf(spec)).@"struct".field_names) |name| {
            fmt = fmt ++ "%%" ++ name ++ " = %" ++ name ++ "%n";
        }
    }
    break :blk fmt ++ "%%%% = %%";
};

const Conversions = .{
    .Y = .{ "{d:0>4}", .year },
    .y = .{ "{d:0>2}", .shortYear },
    .m = .{ "{d:0>2}", .month },
    .d = .{ "{d:0>2}", .day },
    .H = .{ "{d:0>2}", .hour },
    .M = .{ "{d:0>2}", .minute },
    .S = .{ "{d:0>2}", .second },
    .f = .{ "{d:0>6}", .microsecond },
    .s = .{ "{d}", .epochSecond },
};

const Macros = .{
    .F = "%Y-%m-%d",
    .T = "%H:%M:%S",
    .R = "%H:%M",
    .D = "%m/%d/%y",
    .@"@" = "%FT%T.%fZ",
};

test UTC {
    const epoch: UTC = .fromTimestamp(.fromNanoseconds(0));
    const dec2026: UTC = .fromTimestamp(.fromNanoseconds(1_797_004_268_123_456_789));
    {
        var buf: [256]u8 = undefined;
        var writer: Io.Writer = .fixed(&buf);
        try writer.print("{f}", .{epoch});
        try writer.flush();
        try std.testing.expectEqualDeep("1970-01-01T00:00:00.000000Z", writer.buffered());
    }
    {
        var buf: [256]u8 = undefined;
        var writer: Io.Writer = .fixed(&buf);
        try writer.print("{f}", .{dec2026});
        try writer.flush();
        try std.testing.expectEqualDeep("2026-12-11T15:51:08.123456Z", writer.buffered());
    }
}

test strftime {
    const times = .{
        .epoch = UTC.fromTimestamp(.fromNanoseconds(0)),
        .dec2026 = UTC.fromTimestamp(.fromNanoseconds(1_797_004_268_123_456_789)),
    };

    const cases = .{
        .{ .format = "%Y", .want = .{ .epoch = "1970", .dec2026 = "2026" } },
        .{ .format = "%y", .want = .{ .epoch = "70", .dec2026 = "26" } },
        .{ .format = "%m", .want = .{ .epoch = "01", .dec2026 = "12" } },
        .{ .format = "%d", .want = .{ .epoch = "01", .dec2026 = "11" } },
        .{ .format = "%H", .want = .{ .epoch = "00", .dec2026 = "15" } },
        .{ .format = "%M", .want = .{ .epoch = "00", .dec2026 = "51" } },
        .{ .format = "%S", .want = .{ .epoch = "00", .dec2026 = "08" } },
        .{ .format = "%f", .want = .{ .epoch = "000000", .dec2026 = "123456" } },
        .{ .format = "%s", .want = .{ .epoch = "0", .dec2026 = "1797004268" } },
        .{ .format = "%F", .want = .{ .epoch = "1970-01-01", .dec2026 = "2026-12-11" } },
        .{ .format = "%T", .want = .{ .epoch = "00:00:00", .dec2026 = "15:51:08" } },
        .{ .format = "%R", .want = .{ .epoch = "00:00", .dec2026 = "15:51" } },
        .{ .format = "%D", .want = .{ .epoch = "01/01/70", .dec2026 = "12/11/26" } },
        .{ .format = "%@", .want = .{
            .epoch = "1970-01-01T00:00:00.000000Z",
            .dec2026 = "2026-12-11T15:51:08.123456Z",
        } },
        .{ .format = "{%%{%F}%%}", .want = .{
            .epoch = "{%{1970-01-01}%}",
            .dec2026 = "{%{2026-12-11}%}",
        } },
        .{ .format = "100%% {A}", .want = .{
            .epoch = "100% {A}",
            .dec2026 = "100% {A}",
        } },
    };

    inline for (cases) |case| {
        inline for (@typeInfo(@TypeOf(case.want)).@"struct".field_names) |name| {
            var buf: [256]u8 = undefined;
            var writer: Io.Writer = .fixed(&buf);
            try writer.print("{f}", .{@field(times, name).strftime(case.format)});
            try writer.flush();
            try std.testing.expectEqualDeep(@field(case.want, name), writer.buffered());
        }
    }
}
