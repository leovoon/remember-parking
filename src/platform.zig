//! The Android activity calls, wrapped: nanoui's `activityString` and
//! `activityBoolean` exist only in an Android build, so every other build
//! gets a quiet "no" here and the UI keeps working for tests and previews.
const std = @import("std");
const nanoui = @import("nanoui");
const builtin = @import("builtin");

pub const is_android = builtin.abi.isAndroid();

pub fn activityString(gpa: std.mem.Allocator, name: [*:0]const u8) ?[]u8 {
    if (comptime is_android) return nanoui.android.activityString(gpa, name) catch null;
    return null;
}

pub fn activityBool(name: [*:0]const u8) bool {
    if (comptime is_android) return nanoui.android.activityBoolean(name) orelse false;
    return false;
}
