const std = @import("std");
const nanoui = @import("nanoui");
const app = @import("app.zig");

// The Android receiver's native methods, exported from the app's library.
comptime {
    _ = @import("bridge.zig");
}

pub fn main(init: std.process.Init) !void {
    const application = try nanoui.App.create(init, .{ .name = "Remember Parking" });
    defer application.destroy();

    var state: app.State = .{ .gpa = init.gpa, .io = init.io };
    defer state.deinit();

    const window = try application.newWindow(.{
        .title = "Remember Parking",
        .width = 402,
        .height = 874,
        .min_width = 320,
        .min_height = 480,
        .full_bleed = true,
        .content = .{ .view = .init(&state, app.State.view) },
    });
    state.window = window;
    state.refresh();
    nanoui.App.after(1000, &state, app.tick);
    try application.run();
}
