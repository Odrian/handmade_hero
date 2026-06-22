const std = @import("std");

pub fn FixedSizeBuffer(elem: type, size: comptime_int) type {
    comptime {
        if (!(size > 0 and size <= std.math.maxInt(u16))) {
            @compileError("size must be in range");
        }
    }
    return struct {
        buffer: [size]elem = undefined,
        length: u16 = 0,


        pub fn clear(this: *@This()) void {
            this.length = 0;
        }
        pub fn get_slice(this: *@This()) []elem {
            return this.buffer[0..this.length];
        }
        pub fn push(this: *@This(), value: elem) void {
            if (this.length < size) {
                this.buffer[this.length] = value;
                this.length += 1;
            }
        }
    };
}
pub fn SwapBuffer(elem: type) type {
    return struct {
        elems: [2]elem = std.mem.zeroes([2]elem),
        write: *elem = undefined,
        read: *elem = undefined,

        pub fn init(this: *@This()) void {
            this.write = &this.elems[0];
            this.read = &this.elems[1];
        }
        pub fn swap_reset(this: *@This()) void {
            this.read.* = std.mem.zeroes(elem);
            std.mem.swap(*elem, &this.write, &this.read);
        }
        pub fn swap(this: *@This()) void {
            std.mem.swap(*elem, &this.write, &this.read);
        }
    };
}
