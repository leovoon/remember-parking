//! The parking record: an append-only event log, folded into what is parked
//! now and what came before. Pure Zig: the Android receiver, the UI and the
//! tests all go through here.
const std = @import("std");

/// The log's name in the app's files directory.
pub const file_name = "parking.jsonl";

pub const Source = enum {
    bluetooth,
    manual,
    debug,

    fn wire(s: Source) []const u8 {
        return @tagName(s);
    }
};

pub const Spot = struct {
    at_ms: i64,
    lat: f64,
    lon: f64,
    accuracy_m: f32 = 0,
    altitude_m: f64 = 0,
    source: Source = .bluetooth,
    /// What you typed about it: "B2 · 44".
    note: []const u8 = "",
};

pub const State = struct {
    current: ?Spot = null,
    /// Newest first.
    history: std.ArrayListUnmanaged(Spot) = .empty,

    pub fn deinit(self: *State, gpa: std.mem.Allocator) void {
        if (self.current) |spot| gpa.free(spot.note);
        for (self.history.items) |spot| gpa.free(spot.note);
        self.history.deinit(gpa);
    }
};

const Raw = struct {
    kind: []const u8 = "",
    at: i64 = 0,
    lat: f64 = 0,
    lon: f64 = 0,
    acc: f64 = 0,
    alt: f64 = 0,
    src: []const u8 = "",
    text: []const u8 = "",
};

/// Two parks this close together, this soon, are the same one: a Bluetooth
/// flap, or the app and the receiver both saw it.
const same_spot_m = 60.0;
const same_spot_ms = 15 * 60 * 1000;
const history_max = 50;

/// Folds one log line into `state`. Malformed lines are skipped: a half-written
/// last line is normal after a crash.
pub fn applyLine(gpa: std.mem.Allocator, state: *State, line: []const u8) !void {
    const trimmed = std.mem.trim(u8, line, " \t\r\n");
    if (trimmed.len == 0) return;
    const raw = std.json.parseFromSliceLeaky(Raw, gpa, trimmed, .{ .ignore_unknown_fields = true }) catch return;
    const at = raw.at;
    if (std.mem.eql(u8, raw.kind, "park")) {
        const spot: Spot = .{
            .at_ms = at,
            .lat = raw.lat,
            .lon = raw.lon,
            .accuracy_m = @floatCast(raw.acc),
            .altitude_m = raw.alt,
            .source = std.meta.stringToEnum(Source, raw.src) orelse .bluetooth,
            .note = try gpa.dupe(u8, ""),
        };
        errdefer gpa.free(spot.note);
        if (state.current) |*current| {
            if (metersApart(current.*, spot) <= same_spot_m and at - current.at_ms <= same_spot_ms) {
                // The same park seen again: keep the better fix.
                if (spot.accuracy_m > 0 and (current.accuracy_m == 0 or spot.accuracy_m < current.accuracy_m)) {
                    current.lat = spot.lat;
                    current.lon = spot.lon;
                    current.accuracy_m = spot.accuracy_m;
                    current.altitude_m = spot.altitude_m;
                }
                gpa.free(spot.note);
                return;
            }
        }
        try close(gpa, state);
        state.current = spot;
    } else if (std.mem.eql(u8, raw.kind, "note")) {
        if (state.current) |*current| {
            gpa.free(current.note);
            current.note = try gpa.dupe(u8, raw.text);
        }
    } else if (std.mem.eql(u8, raw.kind, "clear")) {
        try close(gpa, state);
    }
}

fn close(gpa: std.mem.Allocator, state: *State) !void {
    if (state.current) |spot| {
        state.current = null;
        try state.history.insert(gpa, 0, spot);
        while (state.history.items.len > history_max) {
            const dropped = state.history.pop().?;
            gpa.free(dropped.note);
        }
    }
}

/// Reads a whole log and folds it.
pub fn load(gpa: std.mem.Allocator, log: []const u8) !State {
    var state: State = .{};
    errdefer state.deinit(gpa);
    var lines = std.mem.splitScalar(u8, log, '\n');
    while (lines.next()) |line| try applyLine(gpa, &state, line);
    return state;
}

/// Metres between two spots, on a round earth: enough for a parking lot.
pub fn metersApart(a: Spot, b: Spot) f64 {
    return metersBetween(a.lat, a.lon, b.lat, b.lon);
}

pub fn metersBetween(lat1: f64, lon1: f64, lat2: f64, lon2: f64) f64 {
    const r = 6371000.0;
    const dlat = std.math.degreesToRadians(lat2 - lat1);
    const dlon = std.math.degreesToRadians(lon2 - lon1);
    const h = std.math.sin(dlat / 2) * std.math.sin(dlat / 2) +
        std.math.cos(std.math.degreesToRadians(lat1)) * std.math.cos(std.math.degreesToRadians(lat2)) *
            std.math.sin(dlon / 2) * std.math.sin(dlon / 2);
    return 2 * r * std.math.asin(@min(1, @sqrt(h)));
}

/// Degrees clockwise from north from the first point to the second.
pub fn bearingFrom(lat1: f64, lon1: f64, lat2: f64, lon2: f64) f64 {
    const p1 = std.math.degreesToRadians(lat1);
    const p2 = std.math.degreesToRadians(lat2);
    const dl = std.math.degreesToRadians(lon2 - lon1);
    const y = std.math.sin(dl) * std.math.cos(p2);
    const x = std.math.cos(p1) * std.math.sin(p2) - std.math.sin(p1) * std.math.cos(p2) * std.math.cos(dl);
    const deg = std.math.radiansToDegrees(std.math.atan2(y, x));
    return if (deg < 0) deg + 360 else deg;
}

fn writePark(gpa: std.mem.Allocator, out: *std.ArrayList(u8), spot: Spot) !void {
    try out.print(gpa, "{{\"kind\":\"park\",\"at\":{d},\"lat\":{d:.7},\"lon\":{d:.7},\"acc\":{d:.1},\"alt\":{d:.1},\"src\":\"{s}\"}}\n", .{
        spot.at_ms, spot.lat, spot.lon, spot.accuracy_m, spot.altitude_m, spot.source.wire(),
    });
}

fn writeNote(gpa: std.mem.Allocator, out: *std.ArrayList(u8), at: i64, text: []const u8) !void {
    try out.print(gpa, "{{\"kind\":\"note\",\"at\":{d},\"text\":{f}}}\n", .{ at, std.json.fmt(text, .{}) });
}

fn writeClear(gpa: std.mem.Allocator, out: *std.ArrayList(u8), at: i64) !void {
    try out.print(gpa, "{{\"kind\":\"clear\",\"at\":{d}}}\n", .{at});
}

fn writeAll(fd: std.c.fd_t, bytes: []const u8) !void {
    // Append, never overwrite: the log fd from openLog has no O_APPEND.
    _ = std.c.lseek(fd, 0, std.c.SEEK.END);
    var left = bytes;
    while (left.len > 0) {
        const n = std.c.write(fd, left.ptr, left.len);
        if (n < 0) return error.WriteFailed;
        left = left[@intCast(n)..];
    }
}

fn readAll(gpa: std.mem.Allocator, fd: std.c.fd_t) ![]u8 {
    const end = std.c.lseek(fd, 0, std.c.SEEK.END);
    if (end < 0) return error.SeekFailed;
    _ = std.c.lseek(fd, 0, std.c.SEEK.SET);
    const buf = try gpa.alloc(u8, @intCast(end));
    errdefer gpa.free(buf);
    var got: usize = 0;
    while (got < buf.len) {
        const n = std.c.read(fd, buf.ptr + got, buf.len - got);
        if (n <= 0) break;
        got += @intCast(n);
    }
    return buf[0..got];
}

/// From the receiver: append a park if it is not the same spot again.
/// Returns whether it wrote.
pub fn recordPark(gpa: std.mem.Allocator, fd: std.c.fd_t, spot: Spot) !bool {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const log = try readAll(a, fd);
    const state = try load(a, log);
    if (state.current) |current| {
        if (metersApart(current, spot) <= same_spot_m and spot.at_ms - current.at_ms <= same_spot_ms) return false;
    }
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try writePark(gpa, &out, spot);
    try writeAll(fd, out.items);
    return true;
}

pub fn recordClear(gpa: std.mem.Allocator, fd: std.c.fd_t, at_ms: i64) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const log = try readAll(a, fd);
    const state = try load(a, log);
    if (state.current == null) return;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try writeClear(gpa, &out, at_ms);
    try writeAll(fd, out.items);
}

/// The level part of a note: "B2 · section 44" and "L3 pillar 7" are "B2" and "L3".
pub fn levelOf(note: []const u8) ?[]const u8 {
    const trimmed = std.mem.trim(u8, note, " \t");
    if (trimmed.len == 0) return null;
    var end: usize = 0;
    while (end < trimmed.len and trimmed[end] != ' ' and trimmed[end] != '·') : (end += 1) {}
    if (end == 0 or end > 8) return null;
    const level = trimmed[0..end];
    // A level has a number in it: "B2", "30", "P1". "a" or "section" is not one.
    for (level) |ch| if (std.ascii.isDigit(ch)) return level;
    return null;
}

/// From the receiver's inline reply: `note_fd` holds what was typed.
pub fn recordNote(gpa: std.mem.Allocator, fd: std.c.fd_t, note_fd: std.c.fd_t, at_ms: i64) !void {
    const note = try readAll(gpa, note_fd);
    defer gpa.free(note);
    try recordNoteText(gpa, fd, note, at_ms);
}

/// The note as the app's own text field has it.
pub fn recordNoteText(gpa: std.mem.Allocator, fd: std.c.fd_t, text: []const u8, at_ms: i64) !void {
    const trimmed = std.mem.trim(u8, text, " \t\r\n");
    if (trimmed.len == 0) return;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try writeNote(gpa, &out, at_ms, trimmed);
    try writeAll(fd, out.items);
}

test "a park is current until cleared, then it is history" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const log =
        \\{"kind":"park","at":1000,"lat":1.30,"lon":103.80,"acc":12,"src":"bluetooth"}
        \\{"kind":"note","at":1100,"text":"B2 · 44"}
        \\{"kind":"clear","at":2000}
        \\
    ;
    const state = try load(gpa, log);
    try std.testing.expect(state.current == null);
    try std.testing.expectEqual(@as(usize, 1), state.history.items.len);
    try std.testing.expectEqualStrings("B2 · 44", state.history.items[0].note);
}

test "the same park twice is one spot, with the better fix" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const log =
        \\{"kind":"park","at":1000,"lat":1.30000,"lon":103.80000,"acc":40}
        \\{"kind":"park","at":2000,"lat":1.30010,"lon":103.80010,"acc":8}
        \\
    ;
    const state = try load(gpa, log);
    try std.testing.expect(state.current != null);
    try std.testing.expectEqual(@as(f32, 8), state.current.?.accuracy_m);
    try std.testing.expectEqual(@as(usize, 0), state.history.items.len);
}

test "a half-written line is skipped" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const log =
        \\{"kind":"park","at":1000,"lat":1.3,"lon":103.8}
        \\{"kind":"park","at":2
    ;
    const state = try load(gpa, log);
    try std.testing.expect(state.current != null);
}

test "distance is in metres, on a round earth" {
    const here: Spot = .{ .at_ms = 0, .lat = 1.3012, .lon = 103.7985 };
    const kl: Spot = .{ .at_ms = 0, .lat = 3.1390, .lon = 101.6869 };
    try std.testing.expectApproxEqAbs(@as(f64, 311000), metersApart(here, kl), 3000);
    try std.testing.expectApproxEqAbs(@as(f64, 50), metersBetween(1.0, 103.0, 1.0004, 103.0), 10);
}

test "bearing points the way you walk" {
    // From the equator east is 90 degrees, north is 0.
    try std.testing.expectApproxEqAbs(@as(f64, 90), bearingFrom(0, 0, 0, 1), 0.01);
    try std.testing.expectApproxEqAbs(@as(f64, 0), bearingFrom(0, 0, 1, 0), 0.01);
}

test "recordPark writes once and not twice for the same spot" {
    const gpa = std.testing.allocator;
    const tmp = std.testing.tmpDir(.{});
    var dir = tmp;
    defer dir.cleanup();
    const file = try dir.dir.createFile(std.testing.io, "parking.jsonl", .{ .read = true });
    defer file.close(std.testing.io);
    const fd = file.handle;
    const spot: Spot = .{ .at_ms = 1000, .lat = 1.3, .lon = 103.8, .accuracy_m = 10, .source = .bluetooth };
    try std.testing.expect(try recordPark(gpa, fd, spot));
    try std.testing.expect(!try recordPark(gpa, fd, spot));
    try recordClear(gpa, fd, 2000);
    const log = try readAll(gpa, fd);
    defer gpa.free(log);
    try std.testing.expect(std.mem.indexOf(u8, log, "\"clear\"") != null);
}

test "a note appends to the log instead of overwriting it" {
    const gpa = std.testing.allocator;
    const tmp = std.testing.tmpDir(.{});
    var dir = tmp;
    defer dir.cleanup();
    {
        const file = try dir.dir.createFile(std.testing.io, "parking.jsonl", .{ .read = true });
        defer file.close(std.testing.io);
        const spot: Spot = .{ .at_ms = 1000, .lat = 1.3, .lon = 103.8, .accuracy_m = 10, .source = .bluetooth };
        try std.testing.expect(try recordPark(gpa, file.handle, spot));
    }
    // Reopen the way the app does: no truncate, no O_APPEND.
    const file = try dir.dir.createFile(std.testing.io, "parking.jsonl", .{ .read = true, .truncate = false });
    defer file.close(std.testing.io);
    try recordNoteText(gpa, file.handle, "B2", 2000);
    const log = try readAll(gpa, file.handle);
    defer gpa.free(log);
    try std.testing.expect(std.mem.startsWith(u8, log, "{\"kind\":\"park\""));
    try std.testing.expect(std.mem.endsWith(u8, log, "{\"kind\":\"note\",\"at\":2000,\"text\":\"B2\"}\n"));
}

test "the level is the first token of a note, whatever the floor" {
    try std.testing.expectEqualStrings("B2", levelOf("B2 · section 44 · pillar D").?);
    try std.testing.expectEqualStrings("L3", levelOf("L3 pillar 7").?);
    try std.testing.expectEqualStrings("30", levelOf("30").?);
    try std.testing.expectEqualStrings("B12", levelOf("  B12  ").?);
    try std.testing.expect(levelOf("   ") == null);
    try std.testing.expect(levelOf("a very long level name") == null);
}
