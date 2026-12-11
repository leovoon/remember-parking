//! What the Android receiver calls: plain C exports, primitive arguments
//! only. Java opens the files and passes their descriptors, so no JNI table
//! is touched here; the parking rules stay in parking.zig.

const std = @import("std");
const parking = @import("parking.zig");

const gpa = std.heap.c_allocator;

export fn Java_dev_leovoon_rememberparking_ParkingReceiver_nativeParked(
    env: ?*anyopaque,
    thiz: ?*anyopaque,
    fd: c_int,
    lat: f64,
    lon: f64,
    acc: f32,
    alt: f64,
    at: i64,
) callconv(.c) void {
    _ = env;
    _ = thiz;
    std.log.info("nativeParked fd={d} lat={d} lon={d}", .{ fd, lat, lon });
    _ = parking.recordPark(gpa, fd, .{
        .at_ms = at,
        .lat = lat,
        .lon = lon,
        .accuracy_m = acc,
        .altitude_m = alt,
        .source = .bluetooth,
    }) catch {};
}

export fn Java_dev_leovoon_rememberparking_ParkingReceiver_nativeCleared(
    env: ?*anyopaque,
    thiz: ?*anyopaque,
    fd: c_int,
    at: i64,
) callconv(.c) void {
    _ = env;
    _ = thiz;
    parking.recordClear(gpa, fd, at) catch {};
}

export fn Java_dev_leovoon_rememberparking_ParkingReceiver_nativeNote(
    env: ?*anyopaque,
    thiz: ?*anyopaque,
    note_fd: c_int,
    store_fd: c_int,
    at: i64,
) callconv(.c) void {
    _ = env;
    _ = thiz;
    parking.recordNote(gpa, store_fd, note_fd, at) catch {};
}
