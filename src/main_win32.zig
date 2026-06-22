const std = @import("std");
const Io = std.Io;

const buildin = @import("builtin");
const INTERNAL = buildin.mode == .Debug;

const win32 = @import("win32");
const win = win32.everything;
const win_ds = win32.media.audio.direct_sound;
const win_audio = win32.media.audio;
const L = win.L;

const engine = @import("engine_api.zig");
const my_io = @import("my_io.zig");
const my_buffer = @import("my_buffer.zig");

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

const Win32Events = struct {
    var _message: win.MSG = undefined;
    fn windows_process_events() void {
        while (true) {
            const message_result = win.PeekMessageW(&_message, g_window, 0, 0, .{ .REMOVE = 1 });
            if (message_result <= 0) break;

            _ = win.TranslateMessage(&_message);
            _ = win.DispatchMessageW(&_message);
        }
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

                Win32Input.keyboard_text_buffer.write.push(key_code);
            },
            // win.WM_SYSKEYDOWN, win.WM_SYSKEYUP, // NOTE: alt+f4 etc work by DefWindowProcW
            win.WM_KEYDOWN, win.WM_KEYUP => {
                if (wParam < std.math.maxInt(u8)) {
                    const key_code: u8 = @intCast(wParam);
                    const is_down = (lParam & (1 << 31)) == 0;
                    Win32Input.keyboard_state.keys[key_code].update_key(is_down);
                }
            },
            win.WM_ACTIVATEAPP => {}, // when window showed after being hidden
            win.WM_PAINT => {
                var paint: win.PAINTSTRUCT = undefined;
                _ = win.BeginPaint(window, &paint);

                const window_rect = get_rect_size(paint.rcPaint);
                Win32BackBuffer.g_back_buffer.copy_to_window(paint.hdc, window_rect);

                _ = win.EndPaint(window, &paint);
            },
            else => {
                return win.DefWindowProcW(window, message, wParam, lParam);
            },
        }

        return result;
    }
};

const Win32BackBuffer = struct {
    info: win.BITMAPINFO = std.mem.zeroes(win.BITMAPINFO),
    buffer: engine.BackBuffer = .{},

    var g_back_buffer: Win32BackBuffer = .{};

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
        buffer.buffer.ptr = win.VirtualAlloc(null, @intCast(buffer_size), .{ .COMMIT = 1, .RESERVE = 1 }, .{ .PAGE_READWRITE = 1 }) orelse win32_panic();
    }
};

const Win32Audio = struct {
    // NOTE: actually is_playing = audio_index != u64_max;
    sound_buffer: ?*win_ds.IDirectSoundBuffer = null,
    last_play_cursor: u32 = NO_LAST_PLAY_CURSOR,

    out_data: engine.AudioBuffer = .{},

    const NO_LAST_PLAY_CURSOR: u32 = std.math.maxInt(u32);

    const channels = 2;
    const bytes_per_sample = 2 * channels;
    const samples_per_second = 48000;
    const audio_buffer_size = samples_per_second * bytes_per_sample * 1;

    const audio_buffer_max_write_ms = 150;
    const audio_buffer_max_write_samples = (samples_per_second * audio_buffer_max_write_ms / std.time.ms_per_s);
    const audio_buffer_max_write_bytes = audio_buffer_max_write_samples * bytes_per_sample;

    const audio_buffer_write_offset_ms = 17;
    const audio_buffer_write_offset = samples_per_second * audio_buffer_write_offset_ms / std.time.ms_per_s * bytes_per_sample; // 8ms

    fn init_direct_sound(sound: *@This(), window: win.HWND) void {
        sound.out_data.samples_per_second = samples_per_second;
        sound.out_data.time = 0;
        sound.out_data.ptr_samples = audio_buffer_max_write_samples;

        const ptr = win.VirtualAlloc(null, audio_buffer_max_write_bytes, .{ .COMMIT = 1, .RESERVE = 1 }, .{ .PAGE_READWRITE = 1 }) orelse win32_panic();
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
        ds_errify(win_ds.DirectSoundCreate(null, &direct_sound, null));

        ds_errify(direct_sound.?.*.SetCooperativeLevel(window, win_ds.DSSCL_PRIORITY));

        var primary_buffer_description = std.mem.zeroes(win_ds.DSBUFFERDESC);
        primary_buffer_description.dwSize = @sizeOf(@TypeOf(primary_buffer_description));
        primary_buffer_description.dwFlags = win_ds.DSBCAPS_PRIMARYBUFFER;

        var primary_buffer: ?*win_ds.IDirectSoundBuffer = undefined;
        ds_errify(direct_sound.?.*.CreateSoundBuffer(&primary_buffer_description, &primary_buffer, null));

        ds_errify(primary_buffer.?.*.SetFormat(&format));

        var buffer_description = std.mem.zeroes(win_ds.DSBUFFERDESC);
        buffer_description.dwSize = @sizeOf(@TypeOf(buffer_description));
        buffer_description.dwFlags = win_ds.DSBCAPS_GETCURRENTPOSITION2;
        buffer_description.lpwfxFormat = &format;
        buffer_description.dwBufferBytes = audio_buffer_size;

        // create actual buffer
        ds_errify(direct_sound.?.*.CreateSoundBuffer(&buffer_description, &sound.sound_buffer, null));
    }

    fn play(sound: *@This()) void {
        ds_errify(sound.sound_buffer.?.Play(0, 0, win_ds.DSBPLAY_LOOPING));
    }

    fn update_audio_buffer(sound: *@This()) void {
        var play_cursor: u32 = 0;
        var write_cursor: u32 = 0;
        ds_errify(sound.sound_buffer.?.*.GetCurrentPosition(&play_cursor, &write_cursor));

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
            ds_errify(sound.sound_buffer.?.*.Lock(audio_offset, audio_size, @ptrCast(&ptr1), &ptr1_len, @ptrCast(&ptr2), &ptr2_len, 0));

            const len1 = @divExact(ptr1_len, bytes_per_sample) * channels;
            const len2 = @divExact(ptr2_len, bytes_per_sample) * channels;
            const offset = skipped_samples * channels;
            const buffer_ptr = sound.out_data.ptr[offset..];

            @memcpy(ptr1.?, buffer_ptr[0..len1]);
            if (ptr2) |ptr2_| {
                @memcpy(ptr2_, buffer_ptr[len1..(len1 + len2)]);
            }

            ds_errify(sound.sound_buffer.?.*.Unlock(ptr1, ptr1_len, ptr2, ptr2_len));
        }

        @memset(sound.out_data.ptr[0 .. audio_buffer_max_write_samples * channels], 0);
        sound.out_data.time += time_delta_samples;
    }

    fn ds_errify(b: win.BOOL) void {
        if (b != 0) win32_panic();
    }
};

const Win32Input = struct {
    var keyboard_state: engine.InputState.KeyboardState = .{};
    var keyboard_text_buffer: my_buffer.SwapBuffer(my_buffer.FixedSizeBuffer(u21, 8)) = .{};

    fn init() void {
        keyboard_text_buffer.init();
    }
    fn get_input_state() engine.InputState {
        var index: u32 = 0;
        while (index < win.XUSER_MAX_COUNT) : (index += 1) {
            var controller_state: win.XINPUT_STATE = undefined;
            if (win.XInputGetState(index, &controller_state) == @intFromEnum(win.ERROR_SUCCESS)) {
                const pad = controller_state.Gamepad;
                _ = pad; // TODO: process pad state
            }
        }

        keyboard_text_buffer.swap_reset();

        return .{
            .keyboard = keyboard_state,
            .keyboard_text_input = keyboard_text_buffer.read.get_slice(),
            // .pad = std.mem.zeroes([4]?engine.InputState.PadState),
        };
    }
};

const Win32EngineDLL = struct {
    var last_write_time: win.FILETIME = undefined;
    var engine_dll: ?win.HINSTANCE = null;
    var update_fn: engine.UpdateAndRenderFn = undefined;
    var init_fn: engine.InitEngineFn = undefined;

    const dll_name = L("engine_lib.dll");
    fn reload() void {
        if (engine_dll != null) {
            win32_errify(win.FreeLibrary(engine_dll));
        }
        engine_dll = win.LoadLibraryW(dll_name) orelse win32_panic();
        last_write_time = get_dll_last_write_time().?;

        update_fn = @ptrCast(win.GetProcAddress(engine_dll, engine.UpdateAndRenderFnName) orelse win32_panic());
        init_fn =   @ptrCast(win.GetProcAddress(engine_dll, engine.InitEngineFnName     ) orelse win32_panic());

        init_fn(&g_io);
    }

    fn hot_reload() void {
        const current_write_time = get_dll_last_write_time() orelse return;

        if (win.CompareFileTime(&current_write_time, &last_write_time) != 0) {
            reload();
        }
    }

    fn get_dll_last_write_time() ?win.FILETIME {
        var data: win.WIN32_FILE_ATTRIBUTE_DATA = undefined;
        if (win.GetFileAttributesExW(
            dll_name,
            win.GetFileExInfoStandard,
            @ptrCast(&data),
        ) == 0) {
            return null;
        }

        return data.ftLastWriteTime;
    }
};

fn win32_errify(b: win.BOOL) void {
    if (b == 0) win32_panic();
}

fn win32_panic() noreturn {
    @panic(win.GetLastError().tagName().?);
}

var g_instance: win.HINSTANCE = undefined;
var g_window: win.HWND = undefined;
var g_io: Io = undefined;

var running = true;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;

    g_instance = win.GetModuleHandleW(null) orelse win32_panic();
    g_io = init.io;

    my_io.init_io(init.io);
    Win32Input.init();
    Win32BackBuffer.g_back_buffer.resize(.{ .height = 720, .width = 1280 });

    const memmory_base_ptr: ?*anyopaque = @ptrFromInt(if (INTERNAL) (1 << 40) else 0);
    const memory: *engine.Memory = @ptrCast(@alignCast(
        win.VirtualAlloc(memmory_base_ptr, @intCast(@sizeOf(engine.Memory)), .{ .COMMIT = 1, .RESERVE = 1 }, .{ .PAGE_READWRITE = 1 }) orelse win32_panic()
    ));

    var window_class = std.mem.zeroes(win.WNDCLASSW);
    window_class.style = .{
        .OWNDC = 1,
        .HREDRAW = 1,
        .VREDRAW = 1,
    };
    window_class.hCursor = win.LoadCursorW(null, win.IDC_ARROW) orelse win32_panic();
    window_class.lpfnWndProc = &Win32Events.WindowProc;
    window_class.hInstance = g_instance;
    window_class.lpszClassName = L("EngineWindowClass");

    win32_errify(win.RegisterClassW(&window_class));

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
    ) orelse win32_panic();

    const dc = win.GetDC(g_window) orelse win32_panic();

    Win32EngineDLL.reload();

    var audio_output = Win32Audio{};
    audio_output.init_direct_sound(g_window);
    audio_output.update_audio_buffer();
    audio_output.play();

    const target_frame_us = @as(comptime_float, std.time.us_per_s) / 60.0;

    var frame_timer = my_io.DebugTimer(.awake){};
    var dt_timer = my_io.DebugTimer(.awake){};
    frame_timer.reset();
    dt_timer.reset();

    var state_capture = engine.StateCapture.init(gpa);

    while (running) {
        Win32Events.windows_process_events();

        var input_state = Win32Input.get_input_state();
        const dt_us = dt_timer.reset_count_micro();

        if (input_state.keyboard.keys['1'].just_pressed != 0) {
            state_capture.capture(memory) catch {};
        }
        if (input_state.keyboard.keys['2'].just_pressed != 0) {
            state_capture.restore(memory);
        }

        if (input_state.keyboard.keys['8'].just_pressed != 0) {
            if (state_capture.state == .recording) {
                state_capture.state = .none;
            } else {
                state_capture.capture(memory) catch {};
                state_capture.state = .recording;
            }
        }
        if (input_state.keyboard.keys['9'].just_pressed != 0) {
            state_capture.restore(memory);
            state_capture.state = .playing;
        }
        if (input_state.keyboard.keys['0'].just_pressed != 0) {
            state_capture.restore(memory);
            state_capture.state = .playing_looped;
        }

        state_capture.update(&input_state, memory);

        Win32EngineDLL.hot_reload();
        Win32EngineDLL.update_fn(
            memory,
            &Win32BackBuffer.g_back_buffer.buffer,
            &audio_output.out_data,
            &input_state,
            dt_us,
        );

        Win32Input.keyboard_state.next_tick();

        audio_output.update_audio_buffer();

        const frame_us = frame_timer.count_micro();
        const target_sleep_us: i32 = @trunc(target_frame_us - frame_us);
        const sleep_us = @max(0, target_sleep_us - 1050); // somehow sleep takes around 1ms more
        if (sleep_us > 0) {
            // sleep for most part
            my_io.sleep(Io.Duration.fromMicroseconds(sleep_us));
        }
        // spin-wait for exact timing
        while (frame_timer.count_micro() < target_frame_us) {}

        frame_timer.last_count = frame_timer.last_count.addDuration(Io.Duration.fromMicroseconds(@intFromFloat(target_frame_us)));
        if (frame_timer.count_micro() > 100) {
            std.debug.print("WARN: frame late for {}us\n", .{ @as(i32, @intFromFloat(frame_timer.count_micro())) });
            frame_timer.reset();
        }

        const window_size = get_window_size(g_window);
        Win32BackBuffer.g_back_buffer.copy_to_window(dc, window_size);

        std.debug.print("frame time: {d} / {d} us\n", .{
            @as(u32, @intFromFloat(frame_us)),
            @as(comptime_int, @intFromFloat(target_frame_us)),
        });
    }

    std.debug.print("exited\n", .{});
}
