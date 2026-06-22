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

pub const StateCapture = struct {
    start_memory: ?*Memory = null,
    inputs: std.array_list.Managed(InputState),
    allocator: std.mem.Allocator,

    play_index: usize = 0,
    state: enum {
        none,
        recording,
        playing,
        playing_looped,
    } = .none,

    pub fn init(gpa: std.mem.Allocator) @This() {
        return .{
            .allocator = gpa,
            .inputs = .init(gpa),
        };
    }

    // TODO: save to file
    pub fn capture(
        this: *@This(),
        memory: *const Memory,
    ) error{OutOfMemory}!void {
        this.inputs.clearRetainingCapacity();

        if (this.start_memory == null) {
            this.start_memory = try this.allocator.create(Memory);
        }
        this.start_memory.?.* = memory.*;
    }

    pub fn restore(
        this: *@This(),
        memory: *Memory,
    ) void {
        memory.* = this.start_memory.?.*;
        this.play_index = 0;
    }

    pub fn update(this: *@This(), input: *InputState, memory: *Memory) void {
        switch (this.state) {
            .none => {
                @branchHint(.likely);
            },
            .recording => {
                this.inputs.append(input.*) catch {
                    std.debug.print("StateCapture: OOM when recording", .{});
                    this.state = .none;
                };
            },
            .playing => {
                if (this.play_index >= this.inputs.items.len) {
                    this.state = .none;
                    return;
                }
                input.* = this.inputs.items[this.play_index];
                this.play_index += 1;
            },
            .playing_looped => {
                if (this.play_index >= this.inputs.items.len) {
                    this.play_index = 0;
                    memory.* = this.start_memory.?.*;
                }
                input.* = this.inputs.items[this.play_index];
                this.play_index += 1;
            },
        }
    }
};
