const std = @import("std");
const Io = std.Io;

const Allocator = std.mem.Allocator;

var global_io: Io = undefined;
var working_dir: Io.Dir = undefined;

pub fn init_io(_io: Io) void {
    global_io = _io;
    working_dir = .cwd();
}

pub fn DebugTimer(clock: Io.Clock) type {
    return struct {
        last_count: Io.Timestamp = Io.Timestamp.zero,

        pub fn reset(this: *@This()) void {
            this.last_count = clock.now(global_io);
        }
        pub fn count_micro(this: *const @This()) f32 {
            const now = clock.now(global_io);

            const delta = this.last_count.durationTo(now);

            return @as(f32, @floatFromInt(delta.nanoseconds)) / std.time.ns_per_us;
        }
        pub fn reset_count_micro(this: *@This()) f32 {
            const now = clock.now(global_io);

            const delta = this.last_count.durationTo(now);

            this.last_count = now;

            return @as(f32, @floatFromInt(delta.nanoseconds)) / std.time.ns_per_us;
        }
    };
}

pub fn sleep(duration: Io.Duration) void {
    global_io.sleep(duration, .awake) catch {};
}

pub fn read_file_blocking(path: []const u8, allocator: Allocator) error{OutOfMemory,FileNotFound}![]u8 {
    var file = working_dir.openFile(global_io, path, .{
        .mode = .read_only,
        .allow_directory = false,
        // .follow_symlinks = false, // TODO: dont work on win32 inside crossover on macos
    }) catch |e| switch (e) {
        error.FileNotFound => return error.FileNotFound,
        else => std.debug.panic("{}", .{e}),
    };
    defer file.close(global_io);

    const size: usize = @intCast((file.stat(global_io) catch unreachable).size);

    const buf: []u8 = allocator.allocWithOptions(u8, size, .@"64", null)
        catch return error.OutOfMemory;

    const n = file.readPositionalAll(global_io, buf, 0)
        catch |e| std.debug.panic("{}", .{e});
    return buf[0..n];
}

pub fn write_file_without_lock(path: []const u8, bytes: []const u8) void {
    var file = working_dir.createFile(global_io, path, .{
        .read = false,
        .truncate = true,
        .lock_nonblocking = true,
        .resolve_beneath = true,
    }) catch |e| std.debug.panic("{}", .{e});
    defer file.close(global_io);

    file.writePositionalAll(global_io, bytes, 0)
        catch |e| std.debug.panic("{}", .{e});
}
