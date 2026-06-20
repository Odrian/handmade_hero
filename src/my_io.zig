const std = @import("std");
const Io = std.Io;

pub var global_io: Io = undefined;

pub fn DebugTimer(clock: Io.Clock) type {
    return struct {
        last_count: Io.Timestamp = Io.Timestamp.zero,

        pub fn reset(this: *@This()) void {
            this.last_count = clock.now(global_io);
        }
        pub fn count_milis(this: *@This()) f32 {
            const now = clock.now(global_io);

            const delta = this.last_count.durationTo(now);

            this.last_count = now;

            return @as(f32, @floatFromInt(delta.nanoseconds)) / std.time.ns_per_ms;
        }
    };
}
