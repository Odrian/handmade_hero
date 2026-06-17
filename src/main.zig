const std = @import("std");
const Io = std.Io;

const win = @import("win32").everything;
const L = win.L;

var g_hInstance: win.HINSTANCE = undefined;
var g_hwnd: win.HWND = undefined;

fn WindowProc(
    window: win.HWND,
    message: u32,
    wParam: win.WPARAM,
    lParam: win.LPARAM,
) callconv(.c) isize {
    const result = 0;

    switch (message) {
        win.WM_SIZE => {
            var rect: win.RECT = undefined;
            _ = win.GetClientRect(window, &rect);

            const width = rect.right - rect.left;
            const height = rect.bottom - rect.top;

            resize_DIB_section(width, height);
        },
        win.WM_DESTROY => {
            running = false;
        },
        win.WM_CLOSE => {
            running = false;
        },
        win.WM_ACTIVATEAPP => {
            std.debug.print("WM_ACTIVATEAPP\n", .{});
        },
        win.WM_PAINT => {
            var paint: win.PAINTSTRUCT = undefined;
            _ = win.BeginPaint(window, &paint);

            // const rect = paint.rcPaint;
            //
            // const x = rect.left;
            // const y = rect.top;
            // const width = rect.right - rect.left;
            // const height = rect.bottom - rect.top;

            update_window(paint.hdc, &paint.rcPaint);

            _ = win.EndPaint(window, &paint);
        },
        else => {
            return win.DefWindowProcW(window, message, wParam, lParam);
        },
    }

    return result;
}

var bitmap_info = std.mem.zeroes(win.BITMAPINFO);
var bitmap_buffer: ?*anyopaque = null;
var bitmap_width: i32 = 0;
var bitmap_height: i32 = 0;

fn resize_DIB_section(width: i32, height: i32) void {
    if (bitmap_buffer != null) {
        _ = win.VirtualFree(bitmap_buffer, 0, .RELEASE);
    }

    const bytes_per_pixel = 4;

    bitmap_width = width;
    bitmap_height = height;

    bitmap_info.bmiHeader = .{
        .biSize = @sizeOf(@TypeOf(bitmap_info)),
        .biWidth = width,
        .biHeight = height,
        .biPlanes = 1,
        .biBitCount = bytes_per_pixel * 8,
        .biCompression = .RGB,
        .biSizeImage = 0,
        .biXPelsPerMeter = 0,
        .biYPelsPerMeter = 0,
        .biClrUsed = 0,
        .biClrImportant = 0,
    };

    const buffer_size = width * height * bytes_per_pixel;
    bitmap_buffer = win.VirtualAlloc(
        null, @intCast(buffer_size),
        .{ .COMMIT = 1 },
        .{ .PAGE_READWRITE = 1 }
    );
    if (bitmap_buffer == null) unreachable;

    var pixel_ptr: [*]u32 = @ptrCast(@alignCast(bitmap_buffer.?));
    for (0..@intCast(height)) |y| {
        for (0..@intCast(width)) |x| {
            if ((x / 20 + y / 20) % 2 == 1) {
                pixel_ptr[0] = 0x00FFFFFF;
            }
            pixel_ptr += 1;
        }
    }
}

fn update_window(
    paint: ?win.HDC,
    window_rect: *win.RECT,
) void {
    const window_width = window_rect.right - window_rect.left;
    const window_height = window_rect.bottom - window_rect.top;

    _ = win.StretchDIBits(
        paint,
        0, 0, bitmap_width, bitmap_height,
        0, 0, window_width, window_height,
        bitmap_buffer,
        &bitmap_info,
        .RGB_COLORS, win.SRCCOPY,
    );
}


var running = true;

pub fn main() !void {
    const hInstance = win.GetModuleHandleW(null);

    var window_class = std.mem.zeroes(win.WNDCLASSW);

    window_class.style = .{
        .OWNDC = 1,
        .HREDRAW = 1,
        .VREDRAW = 1,
    };
    window_class.lpfnWndProc = &WindowProc;
    window_class.hInstance = hInstance;
    window_class.lpszClassName = L("EngineWindowClass");

    if (win.RegisterClassW(&window_class) == 0) unreachable;

    const window = win.CreateWindowExW(
        .{},
        window_class.lpszClassName,
        L("My First Window"),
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
    );
    if (window == null) {
        unreachable;
    }

    var message: win.MSG = undefined;
    while (running) {
        const message_result = win.GetMessageW(&message, null, 0, 0);
        if (message_result <= 0) break;

        _ = win.TranslateMessage(&message);
        _ = win.DispatchMessageW(&message);
    }

    std.debug.print("END", .{});
}
