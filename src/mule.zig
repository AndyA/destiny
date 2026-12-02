const std = @import("std");
const Io = std.Io;
const print = std.debug.print;
const assert = std.debug.assert;

pub fn Strftime(comptime fmt: []const u8) type {
    const FormatToken = union(enum) {
        conv: []const u8,
        literal: []const u8,
    };

    const TokenIter = struct {
        const Self = @This();
        fmt: []const u8,

        pub fn next(self: *Self) ?FormatToken {
            if (self.fmt.len == 0)
                return null;

            if (std.mem.findScalar(u8, self.fmt, '%')) |pos| {
                if (pos == 0) {
                    defer self.fmt = self.fmt[2..];
                    if (self.fmt[1] == '%')
                        return .{ .literal = "%" };
                    return .{ .conv = self.fmt[1..2] };
                }
                defer self.fmt = self.fmt[pos..];
                return .{ .literal = self.fmt[0..pos] };
            }

            defer self.fmt = "";
            return .{ .literal = self.fmt };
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

    const FormatFns = struct {
        pub fn Y(utc: UTC) u16 {
            return utc.year;
        }
        pub fn y(utc: UTC) u7 {
            return @intCast(utc.year % 100);
        }
        pub fn m(utc: UTC) u4 {
            return utc.month;
        }
        pub fn d(utc: UTC) u5 {
            return utc.day;
        }
        pub fn H(utc: UTC) u5 {
            return utc.hour;
        }
        pub fn M(utc: UTC) u6 {
            return utc.minute;
        }
        pub fn S(utc: UTC) u6 {
            return utc.second;
        }
        pub fn f(utc: UTC) u20 {
            return @intCast(utc.nanosecond / std.time.ns_per_us);
        }
        pub fn s(utc: UTC) i64 {
            return utc.ts.toSeconds();
        }
    };

    const spec = blk: {
        var count: usize = 0;
        var print_fmt: []const u8 = "";
        var iter: TokenIter = .{ .fmt = fmt };
        while (iter.next()) |tok| {
            switch (tok) {
                .conv => |conv| {
                    print_fmt = print_fmt ++ @field(FormatSpec, conv).@"0";
                    count += 1;
                },
                .literal => |lit| print_fmt = print_fmt ++ lit,
            }
        }
        break :blk .{ .count = count, .print_fmt = print_fmt };
    };

    const schema = blk: {
        var field_types: [spec.count]type = undefined;
        var field_names: [spec.count][]const u8 = undefined;
        var iter: TokenIter = .{ .fmt = fmt };
        var pos: usize = 0;
        while (iter.next()) |tok| {
            switch (tok) {
                .conv => |conv| {
                    field_types[pos] = @field(FormatSpec, conv).@"1";
                    field_names[pos] = conv;
                    pos += 1;
                },
                .literal => {},
            }
        }
        break :blk .{
            .Payload = @Tuple(&field_types),
            .field_names = field_names,
        };
    };

    return struct {
        const Self = @This();
        utc: UTC,
        pub fn format(self: Self, writer: *Io.Writer) Io.Writer.Error!void {
            var payload: schema.Payload = undefined;
            inline for (schema.field_names, 0..) |field, i| {
                payload[i] = @field(FormatFns, field)(self.utc);
            }

            try writer.print(spec.print_fmt, payload);
        }
    };
}

const UTC = struct {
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
        try self.strftime("%Y-%m-%dT%H:%M:%S.%fZ").format(writer);
    }

    pub fn strftime(self: Self, comptime fmt: []const u8) Strftime(fmt) {
        return Strftime(fmt){ .utc = self };
    }
};

pub fn main(init: std.process.Init) !void {
    const utc: UTC = .fromTimestamp(Io.Timestamp.now(init.io, .real));
    print("{f}\n", .{utc});
    print("{f}\n", .{utc.strftime("%Y-%m-%d %H:%M:%S")});
    print("{f}\n", .{utc.strftime("Now it's %Y-%m-%d (epoch: %s)")});
}

test {
    std.testing.refAllDecls(@This());
}
