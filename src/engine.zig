const std = @import("std");

const my_io = @import("my_io.zig");

pub const WindowSize = struct {
    width: i32,
    height: i32,
};

pub const BackBuffer = struct {
    ptr: ?*anyopaque = null,

    size: WindowSize = std.mem.zeroes(WindowSize),
};

pub const AudioBuffer = struct {
    ptr: [*]i16 = undefined,
    ptr_samples: u32 = 0,
    samples_per_second: u32 = 0,
    time: u64 = 0,
};

pub const InputState = struct{
    keyboard_text_input: []u21,

    // pad: [4]?PadState,
    keyboard: KeyboardState,

    pub const KeyboardState = struct{
        // TODO: platform dependent key enums
        keys: [256]KeyState = std.mem.zeroes([256]KeyState),

        pub fn next_tick(this: *@This()) void {
            for (&this.keys) |*key| {
                key.next_tick();
            }
        }
    };

    pub const PadState = struct{
        buttons: [pad_buttons_count]KeyState,
        left_trigger: u8,
        right_trigger: u8,
        sThumbLX: i16,
        sThumbLY: i16,
        sThumbRX: i16,
        sThumbRY: i16,
    };

    pub const KeyState = packed struct(u4){
        // TODO: maybe capture just is_down + half_presses_count
        was_down: u1,
        is_down: u1,

        just_pressed: u1,
        just_released: u1,

        pub fn update_key(this: *@This(), _is_down: bool) void {
            const is_down: u1 = @intFromBool(_is_down);
            const was_down = this.was_down;

            this.is_down = is_down;
            this.just_pressed = (~was_down) & is_down;
            this.just_released = was_down & (~is_down);
        }
        pub fn next_tick(this: *@This()) void {
            this.was_down = this.is_down;
            this.just_pressed = 0;
            this.just_released = 0;
        }
    };

    const pad_buttons_count = std.meta.fields(pad_buttons).len;
    pub const pad_buttons = enum(u8){
        DPAD_UP = 0,
        DPAD_DOWN,
        DPAD_LEFT,
        DPAD_RIGHT,
        START,
        BACK,
        LEFT_THUMB,
        RIGHT_THUMB,
        LEFT_SHOULDER,
        RIGHT_SHOULDER,
        A,
        B,
        X,
        Y,
    };
};

pub const Memory = struct {
    offsetX: i32 = 0,
    offsetY: i32 = 0,
    buffer: [128]u8,
};

// ---

pub fn update_and_render(
    memory: *Memory,
    buffer: *const BackBuffer,
    audio: *const AudioBuffer,
    input: *const InputState,
    dt_us: f32,
) void {
    _ = dt_us;
    if (input.keyboard.keys['W'].is_down != 0) {
        memory.offsetY += 1;
    }
    if (input.keyboard.keys['S'].is_down != 0) {
        memory.offsetY -= 1;
    }

    update_buffer_image(buffer, memory);
    output_audio(audio);
}

// ---

fn update_buffer_image(_buffer: *const BackBuffer, memory: *Memory) void {
    const buffer = _buffer.*;
    var pixel_ptr: [*]u32 = @ptrCast(@alignCast(buffer.ptr.?));

    const x0 = memory.offsetX;
    const y0 = memory.offsetY;

    var y: i32 = y0;
    while (y < buffer.size.height + y0) : (y += 1) {
        var x: i32 = x0;
        while (x < buffer.size.width + x0) : (x += 1) {
            const d = 40;
            const dx: u32 = @intCast(@mod(x, d));
            const dy: u32 = @intCast(@mod(y, d));
            const bright0: u32 = (dx + dy) * 256 / (d * 2 - 1);
            const bright = bright0 | (bright0 << 8) | (bright0 << 16);

            pixel_ptr[0] = bright;

            pixel_ptr += 1;
        }
    }
    memory.offsetX += 1;
}

fn output_audio(_audio: *const AudioBuffer) void {
    var audio = _audio.*;
    const samples_per_second = audio.samples_per_second;

    const note_c = 261.63; // C4
    const note_eb = 311.13; // Eb4
    const note_e = 329.63; // E4
    const note_g = 392.00; // G4

    const period = @as(f64, @floatFromInt(samples_per_second)) / (std.math.pi * 2);

    for (0..audio.ptr_samples) |_| {
        const minor_magor_period = 2;

        const samples_per_second_f: f32 = @floatFromInt(samples_per_second);
        const fade_samples: f32 = 0.1 * samples_per_second_f; // 10 ms
        const t: f32 = @floatFromInt(audio.time % (minor_magor_period * samples_per_second));

        const env: f32 = if (t < fade_samples)
            t / fade_samples
        else if (t > 2.0 * samples_per_second_f - fade_samples)
            (2.0 * samples_per_second_f - t) / fade_samples
        else
            1.0;

        const _arg: f64 = @as(f64, @floatFromInt(audio.time)) / period;
        const arg: f32 = @floatCast(@mod(_arg, std.math.pi * 2));
        const sin_value = std.math.sin(arg * note_c) + std.math.sin(arg * note_e) + std.math.sin(arg * note_g);
        const sin_value2 = std.math.sin(arg * note_c) + std.math.sin(arg * note_eb) + std.math.sin(arg * note_g);
        const value: i16 = @as(i16, @intFromFloat(sin_value * 1000 * env));
        const value2: i16 = @as(i16, @intFromFloat(sin_value2 * 1000 * env));

        if (audio.time % (minor_magor_period * 2 * samples_per_second) < minor_magor_period * samples_per_second) {
            audio.ptr[0] = value;
            audio.ptr[1] = value;
        } else {
            audio.ptr[0] = value2;
            audio.ptr[1] = value2;
        }
        audio.ptr += 2;
        audio.time += 1;
    }
}
