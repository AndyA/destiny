const std = @import("std");
const Io = std.Io;
const print = std.debug.print;
const assert = std.debug.assert;

const UTC = struct {
    const Self = @This();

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
            .year = year_and_day.year,
            .month = month_and_day.month.numeric(),
            .day = month_and_day.day_index + 1,
            .hour = day_seconds.getHoursIntoDay(),
            .minute = day_seconds.getMinutesIntoHour(),
            .second = day_seconds.getSecondsIntoMinute(),
            .nanosecond = @intCast(ts.toNanoseconds() - seconds * std.time.ns_per_s),
        };
    }

    pub fn microsecond(self: Self) u20 {
        return @intCast(self.nanosecond / std.time.ns_per_us);
    }

    pub fn format(self: Self, writer: *Io.Writer) Io.Writer.Error!void {
        try writer.print(
            "{d:0>4}/{d:0>2}/{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}.{d:0>6}Z",
            .{
                self.year,
                self.month,
                self.day,
                self.hour,
                self.minute,
                self.second,
                self.microsecond(),
            },
        );
    }
};

pub fn main(init: std.process.Init) !void {
    const utc: UTC = .fromTimestamp(Io.Timestamp.now(init.io, .real));
    print("{f}\n", .{utc});
}

test {
    std.testing.refAllDecls(@This());
}
