const std = @import("std");
const Io = std.Io;

const win = @import("win32").everything;
const L = win.L;

var g_hInstance: win.HINSTANCE = undefined;
var g_hwnd: win.HWND = undefined;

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
            .{ .COMMIT = 1 },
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


var running = true;

pub fn main() !void {
    const hInstance = win.GetModuleHandleW(null) orelse unreachable;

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

    global_back_buffer.resize(.{ .height = 720, .width = 1280 });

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

        update_buffer_image(&global_back_buffer);

        const window_size = get_window_size(window);
        global_back_buffer.copy_to_window(dc, window_size);
    }

    std.debug.print("END\n", .{});
}
