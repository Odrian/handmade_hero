const std = @import("std");
const Io = std.Io;

const buildin = @import("builtin");
const INTERNAL = buildin.mode == .Debug;

const win32 = @import("win32");
const win = win32.everything;
const win_ds = win32.media.audio.direct_sound;
const win_audio = win32.media.audio;
const L = win.L;

const engine = @import("engine.zig");
const my_io = @import("my_io.zig");

fn get_window_size(window: win.HWND) engine.WindowSize {
    var rect: win.RECT = undefined;
    _ = win.GetClientRect(window, &rect);

    return get_rect_size(rect);
}

fn get_rect_size(rect: win.RECT) engine.WindowSize {
    return .{
        .width = rect.right - rect.left,
        .height = rect.bottom - rect.top,
    };
}

fn WindowProc(
    window: win.HWND,
    message: u32,
    wParam: win.WPARAM,
    lParam: win.LPARAM,
) callconv(.c) isize {
    const result = 0;

    switch (message) {
        win.WM_SIZE => {},
        win.WM_DESTROY, win.WM_CLOSE => {
            std.debug.print("closed\n", .{});
            running = false;
        },
        win.WM_CHAR => {
            const key_code: u21 = @intCast(wParam);

            keyboard_text_buffer.write.push(key_code);
        },
        // win.WM_SYSKEYDOWN, win.WM_SYSKEYUP, // NOTE: alt+f4 etc work by DefWindowProcW
        win.WM_KEYDOWN, win.WM_KEYUP => {
            if (wParam < std.math.maxInt(u8)) {
                const key_code: u8 = @intCast(wParam);
                const is_down = (lParam & (1 << 31)) == 0;
                keyboard_state.keys[key_code].update_key(is_down);
            }
        },
        win.WM_ACTIVATEAPP => {}, // when window showed after being hidden
        win.WM_PAINT => {
            var paint: win.PAINTSTRUCT = undefined;
            _ = win.BeginPaint(window, &paint);

            const window_rect = get_rect_size(paint.rcPaint);
            global_back_buffer.copy_to_window(paint.hdc, window_rect);

            _ = win.EndPaint(window, &paint);
        },
        else => {
            return win.DefWindowProcW(window, message, wParam, lParam);
        },
    }

    return result;
}

fn FixedSizeBuffer(elem: type, size: comptime_int) type {
    comptime {
        if (!(size > 0 and size <= std.math.maxInt(u16))) {
            @compileError("size must be in range");
        }
    }
    return struct {
        buffer: [size]elem = undefined,
        length: u16 = 0,


        fn clear(this: *@This()) void {
            this.length = 0;
        }
        fn get_slice(this: *@This()) []elem {
            return this.buffer[0..this.length];
        }
        fn push(this: *@This(), value: elem) void {
            if (this.length < size) {
                this.buffer[this.length] = value;
                this.length += 1;
            }
        }
    };
}
fn SwapBuffer(elem: type) type {
    return struct {
        elems: [2]elem = std.mem.zeroes([2]elem),
        write: *elem = undefined,
        read: *elem = undefined,

        fn init(this: *@This()) void {
            this.write = &this.elems[0];
            this.read = &this.elems[1];
        }
        fn swap_reset(this: *@This()) void {
            this.read.* = std.mem.zeroes(elem);
            std.mem.swap(*elem, &this.write, &this.read);
        }
        fn swap(this: *@This()) void {
            std.mem.swap(*elem, &this.write, &this.read);
        }
    };
}

var keyboard_state: engine.InputState.KeyboardState = .{};
var keyboard_text_buffer: SwapBuffer(FixedSizeBuffer(u21, 8)) = .{};

var global_back_buffer: BackBufferWin32 = .{};
const BackBufferWin32 = struct {
    info: win.BITMAPINFO = std.mem.zeroes(win.BITMAPINFO),
    buffer: engine.BackBuffer = .{},

    const bytes_per_pixel: u32 = 4;

    fn copy_to_window(
        buffer: *@This(),
        context: ?win.HDC,
        window_size: engine.WindowSize,
    ) void {
        if (buffer.buffer.ptr == null) unreachable;

        _ = win.StretchDIBits(
            context,
            0,
            0,
            window_size.width,
            window_size.height,
            0,
            0,
            buffer.buffer.size.width,
            buffer.buffer.size.height,
            buffer.buffer.ptr,
            &buffer.info,
            .RGB_COLORS,
            win.SRCCOPY,
        );
    }

    fn resize(buffer: *@This(), window_size: engine.WindowSize) void {
        if (buffer.buffer.ptr != null) {
            _ = win.VirtualFree(buffer.buffer.ptr, 0, .RELEASE);
        }

        buffer.buffer.size = window_size;

        buffer.info.bmiHeader = .{
            .biSize = @sizeOf(win.BITMAPINFOHEADER),
            .biWidth = window_size.width,
            .biHeight = -window_size.height,
            .biPlanes = 1,
            .biBitCount = bytes_per_pixel * 8,
            .biCompression = .RGB,
            .biSizeImage = 0,
            .biXPelsPerMeter = 0,
            .biYPelsPerMeter = 0,
            .biClrUsed = 0,
            .biClrImportant = 0,
        };

        const buffer_size = window_size.width * window_size.height * bytes_per_pixel;
        // VirtualAlloc zeroed memory
        buffer.buffer.ptr = win.VirtualAlloc(null, @intCast(buffer_size), .{ .COMMIT = 1, .RESERVE = 1 }, .{ .PAGE_READWRITE = 1 }) orelse unreachable;
    }
};

const AudioOutput = struct {
    // NOTE: actually is_playing = audio_index != u64_max;
    sound_buffer: ?*win_ds.IDirectSoundBuffer = null,
    last_play_cursor: u32 = NO_LAST_PLAY_CURSOR,

    out_data: engine.AudioBuffer = .{},

    const NO_LAST_PLAY_CURSOR: u32 = std.math.maxInt(u32);

    const channels = 2;
    const bytes_per_sample = 2 * channels;
    const samples_per_second = 48000;
    const audio_buffer_size = samples_per_second * bytes_per_sample * 1;

    const audio_buffer_max_write_ms = 100;
    const audio_buffer_max_write_samples = (samples_per_second * audio_buffer_max_write_ms / std.time.ms_per_s);
    const audio_buffer_max_write_bytes = audio_buffer_max_write_samples * bytes_per_sample;

    const audio_buffer_write_offset_ms = 17;
    const audio_buffer_write_offset = samples_per_second * audio_buffer_write_offset_ms / std.time.ms_per_s * bytes_per_sample; // 8ms

    fn init_direct_sound(sound: *@This(), window: win.HWND) void {
        sound.out_data.samples_per_second = samples_per_second;
        sound.out_data.time = 0;
        sound.out_data.ptr_samples = audio_buffer_max_write_samples;

        const ptr = win.VirtualAlloc(null, audio_buffer_max_write_bytes, .{ .COMMIT = 1, .RESERVE = 1 }, .{ .PAGE_READWRITE = 1 }) orelse unreachable;
        sound.out_data.ptr = @ptrCast(@alignCast(ptr));

        var format = std.mem.zeroes(win_audio.WAVEFORMATEX);
        format.wFormatTag = win_audio.WAVE_FORMAT_PCM;
        format.nChannels = channels;
        format.nSamplesPerSec = samples_per_second;
        format.wBitsPerSample = 16;
        format.nBlockAlign = (format.nChannels * format.wBitsPerSample) / 8;
        format.nAvgBytesPerSec = format.nSamplesPerSec * format.nBlockAlign;
        format.cbSize = 0;

        var direct_sound: ?*win_ds.IDirectSound = undefined;
        if (win_ds.DirectSoundCreate(null, &direct_sound, null) != 0) unreachable;

        if (direct_sound.?.*.SetCooperativeLevel(window, win_ds.DSSCL_PRIORITY) != 0) unreachable;

        var primary_buffer_description = std.mem.zeroes(win_ds.DSBUFFERDESC);
        primary_buffer_description.dwSize = @sizeOf(@TypeOf(primary_buffer_description));
        primary_buffer_description.dwFlags = win_ds.DSBCAPS_PRIMARYBUFFER;

        var primary_buffer: ?*win_ds.IDirectSoundBuffer = undefined;
        if (direct_sound.?.*.CreateSoundBuffer(&primary_buffer_description, &primary_buffer, null) != 0) unreachable;

        if (primary_buffer.?.*.SetFormat(&format) != 0) unreachable;

        var buffer_description = std.mem.zeroes(win_ds.DSBUFFERDESC);
        buffer_description.dwSize = @sizeOf(@TypeOf(buffer_description));
        buffer_description.lpwfxFormat = &format;
        buffer_description.dwBufferBytes = audio_buffer_size;

        // create actual buffer
        if (direct_sound.?.*.CreateSoundBuffer(&buffer_description, &sound.sound_buffer, null) != 0) unreachable;
    }

    fn play(sound: *@This()) void {
        if (sound.sound_buffer.?.Play(0, 0, win_ds.DSBPLAY_LOOPING) != 0) unreachable;
    }

    fn update_audio_buffer(sound: *@This()) void {
        var play_cursor: u32 = 0;
        var write_cursor: u32 = 0;
        if (sound.sound_buffer.?.*.GetCurrentPosition(&play_cursor, &write_cursor) != 0) unreachable;

        if (sound.last_play_cursor == NO_LAST_PLAY_CURSOR) {
            sound.last_play_cursor = play_cursor;
        }

        const time_delta_samples = @divExact((audio_buffer_size + play_cursor - sound.last_play_cursor) % audio_buffer_size, bytes_per_sample);
        const offset_samples = @divExact((audio_buffer_size + write_cursor - sound.last_play_cursor) % audio_buffer_size, bytes_per_sample);
        sound.last_play_cursor = play_cursor;

        // we have sound for [time, time + ptr_samples), where time calculated by previous play_cursor.
        // but already played `offset_samples` samples
        // so we update sound at [time + offset_samples, time + ptr_samples)
        // and we offset all writing by audio_buffer_write_offset, so we can write

        const skipped_samples: u32 = @min(offset_samples, audio_buffer_max_write_samples);
        const audio_offset: u32 = (write_cursor + audio_buffer_write_offset) % audio_buffer_size;
        const audio_size: u32 = (audio_buffer_max_write_samples - skipped_samples) * bytes_per_sample;

        if (audio_size != 0) {
            var ptr1: ?[*]i16 = null;
            var ptr1_len: u32 = 0;
            var ptr2: ?[*]i16 = null;
            var ptr2_len: u32 = 0;
            if (sound.sound_buffer.?.*.Lock(audio_offset, audio_size, @ptrCast(&ptr1), &ptr1_len, @ptrCast(&ptr2), &ptr2_len, 0) != 0) unreachable;

            const len1 = @divExact(ptr1_len, bytes_per_sample) * channels;
            const len2 = @divExact(ptr2_len, bytes_per_sample) * channels;
            const offset = skipped_samples * channels;
            const buffer_ptr = sound.out_data.ptr[offset..];

            @memcpy(ptr1.?, buffer_ptr[0..len1]);
            if (ptr2) |ptr2_| {
                @memcpy(ptr2_, buffer_ptr[len1..(len1 + len2)]);
            }

            if (sound.sound_buffer.?.*.Unlock(ptr1, ptr1_len, ptr2, ptr2_len) != 0) unreachable;
        }

        @memset(sound.out_data.ptr[0 .. audio_buffer_max_write_samples * channels], 0);
        sound.out_data.time += time_delta_samples;
    }
};

var g_instance: win.HINSTANCE = undefined;
var g_window: win.HWND = undefined;

var running = true;

pub fn main(init: std.process.Init) !void {
    my_io.init_io(init.io);
    global_back_buffer.resize(.{ .height = 720, .width = 1280 });
    keyboard_text_buffer.init();

    g_instance = win.GetModuleHandleW(null) orelse unreachable;

    const memmory_base_ptr: ?*anyopaque = @ptrFromInt(if (INTERNAL) (1 << 40) else 0);

    const memory: *engine.Memory = @ptrCast(@alignCast(
        win.VirtualAlloc(memmory_base_ptr, @intCast(@sizeOf(engine.Memory)), .{ .COMMIT = 1, .RESERVE = 1 }, .{ .PAGE_READWRITE = 1 }) orelse unreachable
    ));

    var window_class = std.mem.zeroes(win.WNDCLASSW);
    window_class.style = .{
        .OWNDC = 1,
        .HREDRAW = 1,
        .VREDRAW = 1,
    };
    window_class.hCursor = win.LoadCursorW(null, win.IDC_ARROW) orelse unreachable;
    window_class.lpfnWndProc = &WindowProc;
    window_class.hInstance = g_instance;
    window_class.lpszClassName = L("EngineWindowClass");

    if (win.RegisterClassW(&window_class) == 0) unreachable;

    g_window = win.CreateWindowExW(
        .{},
        window_class.lpszClassName,
        L("Handmade Window"),
        .{
            .VISIBLE = 1,
            // OVERLAPPEDWINDOW
            .TABSTOP = 1,
            .GROUP = 1,
            .THICKFRAME = 1,
            .SYSMENU = 1,
            .DLGFRAME = 1,
            .BORDER = 1,
        },
        win.CW_USEDEFAULT,
        win.CW_USEDEFAULT,
        win.CW_USEDEFAULT,
        win.CW_USEDEFAULT,
        null,
        null,
        g_instance,
        null,
    ) orelse unreachable;

    const dc = win.GetDC(g_window) orelse unreachable;

    var audio_output = AudioOutput{};
    audio_output.init_direct_sound(g_window);
    audio_output.update_audio_buffer();
    audio_output.play();

    var frame_timer = my_io.DebugTimer(.awake){};
    frame_timer.reset();

    var message: win.MSG = undefined;
    while (running) {
        while (true) {
            const message_result = win.PeekMessageW(&message, g_window, 0, 0, .{ .REMOVE = 1 });
            if (message_result <= 0) break;

            _ = win.TranslateMessage(&message);
            _ = win.DispatchMessageW(&message);
        }
        var index: u32 = 0;
        while (index < win.XUSER_MAX_COUNT) : (index += 1) {
            var controller_state: win.XINPUT_STATE = undefined;
            if (win.XInputGetState(index, &controller_state) == @intFromEnum(win.ERROR_SUCCESS)) {
                const pad = controller_state.Gamepad;
                _ = pad; // TODO
            }
        }

        keyboard_text_buffer.swap_reset();
        var input_state: engine.InputState = .{
            .keyboard = keyboard_state,
            .keyboard_text_input = keyboard_text_buffer.read.get_slice(),
            // .pad = std.mem.zeroes([4]?engine.InputState.PadState),
        };

        engine.update_and_render(
            memory,
            &global_back_buffer.buffer,
            &audio_output.out_data,
            &input_state,
        );

        keyboard_state.next_tick();

        audio_output.update_audio_buffer();

        const frame_micro = frame_timer.count_micro();
        const target_frame_micro: comptime_float = @as(comptime_float, std.time.us_per_s) / 60.0;

        const sleep_micro = @max(0, -50 + @as(i32, @trunc(target_frame_micro - frame_micro)));
        if (sleep_micro > 0) {
            const sleep_duration = Io.Duration.fromMicroseconds(sleep_micro);
            my_io.sleep(sleep_duration);
        }
        frame_timer.reset();

        const window_size = get_window_size(g_window);
        global_back_buffer.copy_to_window(dc, window_size);

        std.debug.print("frame time: {d} / {d} us\n", .{
            @as(u32, @intFromFloat(frame_micro)),
            @as(comptime_int, @intFromFloat(target_frame_micro)),
        });
    }

    std.debug.print("END\n", .{});
}
