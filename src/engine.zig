const std = @import("std");

const my_io = @import("my_io.zig");

const engine_api = @import("engine_api.zig");
const WindowSize = engine_api.WindowSize;
const BackBuffer = engine_api.BackBuffer;
const AudioBuffer = engine_api.AudioBuffer;
const InputState = engine_api.InputState;
const Memory = engine_api.Memory;

pub export fn init_engine(
    io: *const std.Io,
) callconv(.c) void {
    my_io.init_io(io.*);
}

pub export fn update_and_render(
    memory: *Memory,
    buffer: *const BackBuffer,
    audio: *const AudioBuffer,
    input: *const InputState,
    dt_us: f32,
) callconv(.c) void {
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
