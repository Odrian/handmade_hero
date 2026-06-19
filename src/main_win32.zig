const std = @import("std");
const Io = std.Io;

const win32 = @import("win32");
const win = win32.everything;
const win_ds = win32.media.audio.direct_sound;
const win_audio = win32.media.audio;
const L = win.L;

var g_hInstance: win.HINSTANCE = null;
var g_hwnd: win.HWND = null;


const WindowSize = struct  {
    width: i32, height: i32,
};

fn get_window_size(window: win.HWND) WindowSize {
    var rect: win.RECT = undefined;
    _ = win.GetClientRect(window, &rect);

    return get_rect_size(rect);
}

fn get_rect_size(rect: win.RECT) WindowSize {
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
        // win.WM_SYSKEYDOWN, win.WM_SYSKEYUP, // NOTE: alt+f4 etc work by DefWindowProcW
        win.WM_KEYDOWN, win.WM_KEYUP => {
            const key_code: u16 = @intCast(wParam);
            const was_down = (lParam & (1 << 30)) != 0;
            const is_down = (lParam & (1 << 31)) == 0;

            const event = KeyboardEvent{
                .key_code = key_code,

                .was_down = was_down,
                .is_down = is_down,

                .just_pressed = is_down & !was_down,
                .just_released = !is_down & was_down,
            };
            _ = event;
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

var global_back_buffer: BackBuffer = .{};
const BackBuffer = struct {
    info: win.BITMAPINFO = std.mem.zeroes(win.BITMAPINFO),
    buffer: ?*anyopaque = null,

    size: WindowSize = std.mem.zeroes(WindowSize),

    const bytes_per_pixel: u32 = 4;

    fn copy_to_window(
        buffer: *@This(),
        context: ?win.HDC,
        window_size: WindowSize,
    ) void {
        if (buffer.buffer == null) unreachable;

        _ = win.StretchDIBits(
            context,
            0, 0, window_size.width, window_size.height,
            0, 0, buffer.size.width, buffer.size.height,
            buffer.buffer,
            &buffer.info,
            .RGB_COLORS, win.SRCCOPY,
        );
    }

    fn resize(buffer: *@This(), window_size: WindowSize) void {
        if (buffer.buffer != null) {
            _ = win.VirtualFree(buffer.buffer, 0, .RELEASE);
        }

        buffer.size = window_size;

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
        buffer.buffer = win.VirtualAlloc(
            null, @intCast(buffer_size),
            .{ .COMMIT = 1, .RESERVE = 1 },
            .{ .PAGE_READWRITE = 1 }
        ) orelse unreachable;
    }
};

var offsetX: u32 = 0;
var offsetY: u32 = 0;
fn update_buffer_image(buffer: *BackBuffer) void {
    var pixel_ptr: [*]u32 = @ptrCast(@alignCast(buffer.buffer.?));
    var y: u32 = 0;
    while (y < buffer.size.height) : (y += 1) {
        var x: u32 = 0;
        while (x < buffer.size.width) : (x += 1) {
            const d: u32 = 40;
            const dx: u32 = (x + offsetX / 5) % d;
            const dy: u32 = (y + offsetY) % d;
            const bright0: u32 = (dx + dy) * 256 / (d * 2 - 1);
            const bright = bright0 | (bright0 << 8) | (bright0 << 16);

            pixel_ptr[0] = bright;

            pixel_ptr += 1;
        }
    }
    offsetX += 1;
}

const KeyboardEvent = struct {
    key_code: u16,

    was_down: bool,
    is_down: bool,

    just_pressed: bool,
    just_released: bool,
};

const AudioOutput = struct {
    // NOTE: actually is_playing = audio_index != u64_max;
    audio_index: u64 = std.math.maxInt(u64),

    sound_buffer: ?*win_ds.IDirectSoundBuffer = null,

    const samples_per_second: u32 = 48000;
    const audio_buffer_size: u32 = 48000*4 * 1;
    const audio_buffer_max_write: u32 = std.mem.alignBackward(u32, (audio_buffer_size / 2), 4); // 3 frame in 60 fps

    fn init_direct_sound(sound: *@This(), window: win.HWND) void {
        var format = std.mem.zeroes(win_audio.WAVEFORMATEX);
        format.wFormatTag = win_audio.WAVE_FORMAT_PCM;
        format.nChannels = 2;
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

        if (sound.audio_index == std.math.maxInt(u64)) {
            // probably assumes Play already called
            sound.audio_index = @divExact(write_cursor, 4);
        }

        const audio_offset: u32 = @intCast((sound.audio_index*4) % @as(u64, @intCast(audio_buffer_size)));
        const audio_size: u32 = (write_cursor + audio_buffer_max_write + (audio_buffer_size - audio_offset)) % audio_buffer_size;

        if (audio_size == 0) return;

        var ptr1: ?[*]i16 = null;
        var ptr1_len: u32 = 0;
        var ptr2: ?[*]i16 = null;
        var ptr2_len: u32 = 0;
        if (sound.sound_buffer.?.*.Lock(audio_offset, audio_size, @ptrCast(&ptr1), &ptr1_len, @ptrCast(&ptr2), &ptr2_len, 0) != 0) unreachable;

        if (ptr1_len % 4 != 0) unreachable;
        if (ptr2_len % 4 != 0) unreachable;

        sound.write_chunk(ptr1, ptr1_len);
        sound.write_chunk(ptr2, ptr2_len);

        if (sound.sound_buffer.?.*.Unlock(ptr1, ptr1_len, ptr2, ptr2_len) != 0) unreachable;
    }
    fn write_chunk(sound: *@This(), ptr_: ?[*]i16, ptr_len: u32) void {
        const note_c = 261.63;  // C4
            const note_eb = 311.13; // Eb4
            const note_e = 329.63;  // E4
            const note_g = 392.00;  // G4

        const period: comptime_float = @as(f32, @floatFromInt(samples_per_second)) / (std.math.pi * 2);

        if (ptr_ == null) return;

        var ptr: [*]i16 = ptr_.?;
        var index: u32 = 0;
        while (index < ptr_len) : (index += 4) {
            const minor_magor_period = 2;

            const samples_per_second_f: f32 = @floatFromInt(samples_per_second);
            const fade_samples: f32 = 0.1 * samples_per_second_f; // 10 ms
                const phase = @as(f32, @floatFromInt(sound.audio_index));
            const t = @mod(phase, minor_magor_period * samples_per_second_f);

            const env: f32 = if (t < fade_samples)
                t / fade_samples
            else if (t > 2.0 * samples_per_second_f - fade_samples)
                    (2.0 * samples_per_second_f - t) / fade_samples
                else
                    1.0;

            const arg = @as(f32, @floatFromInt(sound.audio_index)) / period;
            const sin_value = std.math.sin(arg * note_c) + std.math.sin(arg * note_e) + std.math.sin(arg * note_g);
            const sin_value2 = std.math.sin(arg * note_c) + std.math.sin(arg * note_eb) + std.math.sin(arg * note_g);
            const value: i16 = @as(i16, @intFromFloat(sin_value * 1000 * env));
            const value2: i16 = @as(i16, @intFromFloat(sin_value2 * 1000 * env));

            if (sound.audio_index % (minor_magor_period*2*samples_per_second) < minor_magor_period*samples_per_second) {
                ptr[0] = value;
                ptr[1] = value;
            } else {
                ptr[0] = value2;
                ptr[1] = value2;
            }
            ptr += 2;
            sound.audio_index += 1;
        }
    }
};


fn DebugTimer(clock: Io.Clock) type {
    return struct {
        last_count: Io.Timestamp = Io.Timestamp.zero,

        fn reset(this: *@This()) void {
            this.last_count = clock.now(global_io);
        }
        fn count_milis(this: *@This()) f32 {
            const now = clock.now(global_io);

            const delta = this.last_count.durationTo(now);

            this.last_count = now;

            return @as(f32, @floatFromInt(delta.nanoseconds)) / std.time.ns_per_ms;
        }
    };
}

var running = true;

var global_io: Io = undefined;
pub fn main(init: std.process.Init) !void {
    global_io = init.io;

    const hInstance = win.GetModuleHandleW(null) orelse unreachable;

    global_back_buffer.resize(.{ .height = 720, .width = 1280 });

    var window_class = std.mem.zeroes(win.WNDCLASSW);
    window_class.style = .{
        .OWNDC = 1,
        .HREDRAW = 1,
        .VREDRAW = 1,
    };
    window_class.hCursor = win.LoadCursorW(null, win.IDC_ARROW) orelse unreachable;
    window_class.lpfnWndProc = &WindowProc;
    window_class.hInstance = hInstance;
    window_class.lpszClassName = L("EngineWindowClass");

    if (win.RegisterClassW(&window_class) == 0) unreachable;

    const window = win.CreateWindowExW(
        .{},
        window_class.lpszClassName,
        L("Handmade Window"),
        .{
            .VISIBLE = 1,
            // OVERLAPPEDWINDOW
            .TABSTOP = 1, .GROUP = 1, .THICKFRAME = 1, .SYSMENU = 1, .DLGFRAME = 1, .BORDER = 1,
        },
        win.CW_USEDEFAULT,
        win.CW_USEDEFAULT,
        win.CW_USEDEFAULT,
        win.CW_USEDEFAULT,
        null,
        null,
        hInstance,
        null,
    ) orelse unreachable;

    const dc = win.GetDC(window) orelse unreachable;

    var sound_output = AudioOutput{};
    sound_output.init_direct_sound(window);
    sound_output.update_audio_buffer();
    sound_output.play();

    var frame_timer = DebugTimer(.awake){};
    frame_timer.reset();

    var message: win.MSG = undefined;
    while (running) {
        while (true) {
            const message_result = win.PeekMessageW(
                &message, window,
                0, 0,
                .{ .REMOVE = 1 }
            );
            if (message_result <= 0) break;

            _ = win.TranslateMessage(&message);
            _ = win.DispatchMessageW(&message);
        }
        var index: u32 = 0;
        while (index < win.XUSER_MAX_COUNT) : (index += 1) {
            var controller_state: win.XINPUT_STATE = undefined;
            if (win.XInputGetState(index, &controller_state) == @intFromEnum(win.ERROR_SUCCESS)) {
                const pad = controller_state.Gamepad;
                _ = pad;
            }
        }

        update_buffer_image(&global_back_buffer);

        const window_size = get_window_size(window);
        global_back_buffer.copy_to_window(dc, window_size);

        sound_output.update_audio_buffer();

        std.debug.print("frame time: {d}ms\n", .{ frame_timer.count_milis() });
    }

    std.debug.print("END\n", .{});
}
