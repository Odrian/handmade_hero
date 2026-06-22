const std = @import("std");

pub const UpdateAndRenderFnName = "update_and_render";
pub const UpdateAndRenderFn = *const fn (
    memory: *Memory,
    buffer: *const BackBuffer,
    audio: *const AudioBuffer,
    input: *const InputState,
    dt_us: f32,
) callconv(.c) void;

pub const InitEngineFnName = "init_engine";
pub const InitEngineFn = *const fn(
    io: *const std.Io,
) callconv(.c) void;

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

pub const InputState = struct {
    keyboard_text_input: []u21,
    keyboard: KeyboardState,

    pub const KeyboardState = struct {
        keys: [256]KeyState = std.mem.zeroes([256]KeyState),

        pub fn next_tick(this: *@This()) void {
            for (&this.keys) |*key| {
                key.next_tick();
            }
        }
    };

    pub const PadState = struct {
        buttons: [pad_buttons_count]KeyState,
        left_trigger: u8,
        right_trigger: u8,
        sThumbLX: i16,
        sThumbLY: i16,
        sThumbRX: i16,
        sThumbRY: i16,
    };

    pub const KeyState = packed struct(u4) {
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
    pub const pad_buttons = enum(u8) {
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
