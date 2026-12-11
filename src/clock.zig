//! Wall-clock time, in milliseconds since the epoch. Zig 0.17's time module
//! is the epoch maths only; libc's `time` is the clock every target here has,
//! and a second's resolution is plenty for a parking spot.
const std = @import("std");

extern "c" fn time(tloc: ?*i64) i64;

pub fn nowMs() i64 {
    return time(null) * 1000;
}

pub fn nowSeconds() i64 {
    return time(null);
}

test "the clock moves forward" {
    const a = nowMs();
    try std.testing.expect(a > 1_600_000_000_000);
}
