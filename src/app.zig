//! Remember Parking: one screen for the spot you are in, one for where you
//! have been, one for the car and the permissions. The parking record and
//! its rules live in parking.zig; this file is what you see and touch.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const parking = @import("parking.zig");
const draw = @import("draw.zig");
const platform = @import("platform.zig");
const clock_ms = @import("clock.zig");

pub const paper = ui.Color.hex(0xf7f3e8);
pub const card_bg = ui.Color.hex(0xfffcf4);
pub const ink = ui.Color.hex(0x2b2a27);
pub const muted = ui.Color.hex(0x807a6e);
pub const faint = ui.Color.hex(0xb8b1a2);
pub const accent = ui.Color.hex(0xd2f7f7);
pub const accent_deep = ui.Color.hex(0x8fc9d4);
pub const mint = ui.Color.hex(0x9fc4ae);
pub const pink = ui.Color.hex(0xf3b6b0);

const Screen = enum { park, history, settings, note };

/// Older than this and a location says where you were, not where you are.
const stale_fix_ms: i64 = 30 * 60 * 1000;

const Fix = struct {
    lat: f64 = 0,
    lon: f64 = 0,
    acc: f64 = 0,
    bearing: f64 = 0,
    speed: f64 = 0,
    at: i64 = 0,
};

pub const State = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    window: ?*nanoui.Window = null,
    screen: Screen = .park,

    files_path: []u8 = &.{},
    car_name: []u8 = &.{},
    car_mac: []u8 = &.{},
    fix: ?Fix = null,
    heading_deg: f32 = 0,
    tz_min: i32 = 0,
    asked_tz: bool = false,

    perm_location: bool = false,
    perm_background: bool = false,
    perm_bt: bool = false,
    perm_notif: bool = false,

    store: parking.State = .{},
    log: []u8 = &.{},
    note: ui.TextBuffer = .{},
    prefix: u8 = 0, // 0 = B, 1 = L, 2 = P

    pub fn deinit(s: *State) void {
        for ([_]*[]u8{ &s.files_path, &s.car_name, &s.car_mac, &s.log }) |field| {
            if (field.len > 0) s.gpa.free(field.*);
        }
        s.store.deinit(s.gpa);
        s.note.deinit();
    }

    fn setField(s: *State, field: *[]u8, value: []const u8) void {
        if (std.mem.eql(u8, field.*, value)) return;
        const copy = s.gpa.dupe(u8, value) catch return;
        if (field.len > 0) s.gpa.free(field.*);
        field.* = copy;
    }

    fn pollString(s: *State, name: [*:0]const u8, field: *[]u8) void {
        const value = platform.activityString(s.gpa, name) orelse return;
        defer s.gpa.free(value);
        s.setField(field, value);
    }

    /// The Android facts: car, permissions, where the phone is, which way it
    /// points, the clock's offset. Once a second is enough for all of it.
    pub fn refresh(s: *State) void {
        if (s.files_path.len == 0) s.pollString("filesPath", &s.files_path);
        s.pollString("carName", &s.car_name);
        s.pollString("carMac", &s.car_mac);
        s.perm_location = platform.activityBool("hasFineLocation");
        s.perm_background = platform.activityBool("hasBackgroundLocation");
        s.perm_bt = platform.activityBool("hasBluetoothConnect");
        s.perm_notif = platform.activityBool("hasNotifications");
        if (!s.asked_tz) {
            if (platform.activityString(s.gpa, "timezoneOffsetMinutes")) |v| {
                defer s.gpa.free(v);
                s.tz_min = std.fmt.parseInt(i32, v, 10) catch 0;
                s.asked_tz = true;
            }
        }
        if (platform.activityString(s.gpa, "locationJson")) |json| {
            defer s.gpa.free(json);
            var arena: std.heap.ArenaAllocator = .init(s.gpa);
            defer arena.deinit();
            const parsed: ?Fix = std.json.parseFromSliceLeaky(Fix, arena.allocator(), json, .{ .ignore_unknown_fields = true }) catch null;
            // A fix from another city, hours old, is worse than none: it is
            // not where you are now.
            s.fix = if (parsed) |f| (if (f.lat == 0 and f.lon == 0) null else if (clock_ms.nowMs() - f.at > stale_fix_ms) null else f) else null;
        }
        if (platform.activityString(s.gpa, "heading")) |h| {
            defer s.gpa.free(h);
            s.heading_deg = std.fmt.parseFloat(f32, h) catch 0;
        }
        s.reload();
    }

    /// Re-reads the log when it changed: the receiver may have written to it
    /// while the app was open.
    fn reload(s: *State) void {
        if (s.files_path.len == 0) return;
        const path = std.fmt.allocPrint(s.gpa, "{s}/{s}", .{ s.files_path, parking.file_name }) catch return;
        defer s.gpa.free(path);
        const data = std.Io.Dir.cwd().readFileAlloc(s.io, path, s.gpa, .limited(1 << 20)) catch return;
        defer s.gpa.free(data);
        if (s.log.len > 0 and std.mem.eql(u8, s.log, data)) return;
        s.setField(&s.log, data);
        s.store.deinit(s.gpa);
        s.store = parking.load(s.gpa, s.log) catch .{};
    }

    fn openLog(s: *State) ?std.Io.File {
        if (s.files_path.len == 0) return null;
        const path = std.fmt.allocPrint(s.gpa, "{s}/{s}", .{ s.files_path, parking.file_name }) catch return null;
        defer s.gpa.free(path);
        return std.Io.Dir.cwd().createFile(s.io, path, .{ .read = true, .truncate = false }) catch null;
    }

    fn savePark(s: *State) void {
        const fix = s.fix orelse return;
        if (fix.lat == 0 and fix.lon == 0) return;
        const file = s.openLog() orelse return;
        defer file.close(s.io);
        _ = parking.recordPark(s.gpa, file.handle, .{
            .at_ms = clock_ms.nowMs(),
            .lat = fix.lat,
            .lon = fix.lon,
            .accuracy_m = @floatCast(fix.acc),
            .source = .manual,
        }) catch {};
        nanoui.haptics.notify(.success);
        s.reload();
    }

    fn saveNote(s: *State) void {
        const text = std.mem.trim(u8, s.note.text(), " \t\r\n");
        if (text.len == 0) return;
        const file = s.openLog() orelse return;
        defer file.close(s.io);
        parking.recordNoteText(s.gpa, file.handle, text, clock_ms.nowMs()) catch {};
        s.note.clear();
        s.screen = .park;
        nanoui.haptics.selection();
        s.reload();
    }

    fn setLevel(s: *State, level: []const u8) void {
        const file = s.openLog() orelse return;
        defer file.close(s.io);
        parking.recordNoteText(s.gpa, file.handle, level, clock_ms.nowMs()) catch {};
        nanoui.haptics.selection();
        s.reload();
        s.screen = .park;
    }

    fn clearSpot(s: *State) void {
        const file = s.openLog() orelse return;
        defer file.close(s.io);
        parking.recordClear(s.gpa, file.handle, clock_ms.nowMs()) catch {};
        nanoui.haptics.notify(.success);
        s.reload();
    }

    fn chooseCar(s: *State) void {
        _ = platform.activityBool("pickCar");
        s.refresh();
    }

    fn grantNext(s: *State) void {
        _ = platform.activityBool("requestNextPermission");
        s.refresh();
    }

    fn backgroundLocation(s: *State) void {
        _ = s;
        _ = platform.activityBool("openBackgroundLocationSettings");
    }

    fn openMaps(s: *State, c: *ui.Context, spot: parking.Spot) void {
        _ = s;
        const url = c.print("geo:{d:.6},{d:.6}?q={d:.6},{d:.6} (parked)", .{ spot.lat, spot.lon, spot.lat, spot.lon });
        _ = nanoui.shell.openUrl(url);
    }

    fn connected(s: *const State) bool {
        return s.car_mac.len > 0;
    }

    fn allowed(s: *const State) bool {
        return s.perm_location and s.perm_notif and s.perm_bt;
    }

    fn mood(s: *const State) draw.Mood {
        const spot = s.store.current orelse return .sleeping;
        if (clock_ms.nowMs() - spot.at_ms > 3 * 60 * 60 * 1000) return .worried;
        if (spot.note.len > 0) return .happy;
        return .content;
    }

    fn subtitle(s: *const State) []const u8 {
        if (s.store.current != null) return "I have your spot.";
        return "Your spot, kept.";
    }

    pub fn view(s: *State, c: *ui.Context) void {
        // The Android back key arrives as Escape: leave a screen for home.
        // On the home screen it is not taken, so the app goes to background.
        if (s.screen != .park and c.shortcut(.{ .key = ui.Shortcut.escape })) s.screen = .park;
        tz_holder = s.tz_min;
        const page = ui.div(c).column().sizeFull().bg(paper).pt(c.safe_area.top).pb(c.safe_area.bottom);
        defer page.end();
        const scroll = ui.div(c).column().grow().wFull().scrollY().gap(18).px(22).pt(14).pb(120);
        defer scroll.end();
        s.header(c);
        switch (s.screen) {
            .park => s.parkScreen(c),
            .history => s.historyScreen(c),
            .settings => s.settingsScreen(c),
            .note => s.noteScreen(c),
        }
    }

    fn header(s: *State, c: *ui.Context) void {
        const row = ui.div(c).row().wFull().itemsCenter().gap(10);
        defer row.end();
        {
            const words = ui.div(c).column().grow().gap(1);
            defer words.end();
            ui.text(c, "Remember Parking", .{ .size = 25, .weight = .bold, .color = ink });
            ui.text(c, s.subtitle(), .{ .size = 13, .color = muted });
        }
        const back = s.screen != .park;
        const b = ui.div(c).w(42).h(42).roundedFull().bg(ink.alpha(0.06)).center().control();
        defer b.end();
        if (b.clicked()) s.screen = if (back) .park else .settings;
        ui.icon(c, if (back) "chevron.left" else "gearshape", .{ .size = 18, .color = ink });
    }

    fn parkScreen(s: *State, c: *ui.Context) void {
        s.sealCard(c);
        if (!s.connected() or !s.allowed()) s.setupCard(c);
        if (s.store.current) |spot| {
            s.ticket(c, spot);
            s.compassCard(c, spot);
            s.spotActions(c, spot);
        } else {
            s.emptyCard(c);
        }
        if (s.store.history.items.len > 0) {
            s.section(c, "Before", if (s.store.history.items.len > 2) "See all" else "");
            for (s.store.history.items[0..@min(2, s.store.history.items.len)], 0..) |spot, i| {
            ui.key(c, c.print("recent-{d}", .{i}));
            s.historyRow(c, spot);
        }
        }
    }

    fn sealCard(s: *State, c: *ui.Context) void {
        const card = ui.div(c).column().wFull().itemsCenter().gap(2).pt(6).pb(10);
        defer card.end();
        const cv = ui.canvas(c, .{ .width = .{ .px = 220 }, .height = .{ .px = 140 } });
        draw.seal(cv, s.mood());
        const line = switch (s.mood()) {
            .sleeping => "Nothing parked. I'm snoozing.",
            .content => "Spot saved. Add a level if you can.",
            .happy => "Spot saved, with the level. Good.",
            .worried => "That spot is getting old. Still yours?",
        };
        ui.text(c, line, .{ .size = 13, .color = muted });
    }

    fn setupCard(s: *State, c: *ui.Context) void {
        const card = ui.div(c).column().wFull().gap(12).p(18).rounded(20).bg(mint.alpha(0.18)).border(mint.alpha(0.5));
        defer card.end();
        ui.text(c, "First, a few things", .{ .size = 17, .weight = .bold, .color = ink });
        if (!s.connected()) {
            ui.text(c, "Which Bluetooth is your car? I listen for it leaving.", .{ .size = 13, .color = muted, .wrap = true });
            if (widePill(c, "Choose your car", ink, .white)) s.chooseCar();
        }
        if (!s.allowed()) {
            ui.text(c, "I need location and notifications to save a spot and remind you.", .{ .size = 13, .color = muted, .wrap = true });
            if (widePill(c, "Allow them", ink, .white)) s.grantNext();
        }
        if (!s.perm_background and s.perm_location) {
            ui.text(c, "One more: allow location \"all the time\", so I can save it while you drive away.", .{ .size = 13, .color = muted, .wrap = true });
            if (widePill(c, "Open settings", ink, .white)) s.backgroundLocation();
        }
    }

    fn emptyCard(s: *State, c: *ui.Context) void {
        const card = ui.div(c).column().wFull().gap(12).p(20).rounded(20).bg(card_bg).border(ink.alpha(0.08));
        defer card.end();
        ui.text(c, "No car parked right now.", .{ .size = 16, .weight = .semibold, .color = ink });
        ui.text(c, "When you park, I'll keep it until you come back.", .{ .size = 13, .color = muted, .wrap = true });
        if (s.fix == null) {
            ui.text(c, "Waiting for a location fix\u{2026}", .{ .size = 13, .color = faint });
        } else if (widePill(c, "Save my parking here", accent, ink)) s.savePark();
    }

    fn ticket(s: *State, c: *ui.Context, spot: parking.Spot) void {
        const card = ui.div(c).column().wFull().gap(10).p(18).rounded(20).bg(card_bg)
            .shadow(.{ .color = ink.alpha(0.10), .blur = 26, .y = 10 }).rotate(-0.012);
        defer card.end();
        {
            const row = ui.div(c).row().wFull().itemsCenter();
            defer row.end();
            ui.text(c, "PARKING TICKET", .{ .size = 10, .weight = .bold, .color = muted, .tracking = 1.8 });
            ui.spacer(c);
            ui.text(c, clock(c, spot.at_ms), .{ .size = 12, .weight = .semibold, .color = muted, .tabular = true, .mono = true });
        }
        {
            const cv = ui.canvas(c, .{ .width = .fill, .height = .{ .px = 2 } });
            draw.tearLine(cv);
        }
        {
            const line = ui.div(c).row().wFull().itemsCenter().gap(8).py(2).control();
            defer line.end();
            if (spot.note.len > 0) {
                ui.text(c, spot.note, .{ .size = 30, .weight = .bold, .color = ink });
            } else {
                ui.text(c, "Level · section · pillar", .{ .size = 17, .italic = true, .color = faint });
            }
            ui.spacer(c);
            ui.icon(c, "pencil", .{ .size = 15, .color = faint });
            if (line.clicked()) {
                s.note.set(spot.note);
                s.prefix = 0;
                if (parking.levelOf(spot.note)) |level| {
                    s.prefix = switch (std.ascii.toUpper(level[0])) {
                        'L' => 1,
                        'P' => 2,
                        else => 0,
                    };
                }
                s.screen = .note;
            }
        }
        {
            const row = ui.div(c).row().wFull().itemsCenter().gap(8);
            defer row.end();
            ui.text(c, age(c, spot.at_ms), .{ .size = 12, .color = muted });
            ui.spacer(c);
            if (spot.accuracy_m > 0) ui.text(c, c.print("±{d:.0} m", .{spot.accuracy_m}), .{ .size = 12, .color = muted, .tabular = true });
        }
        {
            const cv = ui.canvas(c, .{ .width = .fill, .height = .{ .px = 16 } });
            draw.barcode(cv, @intCast(@max(1, spot.at_ms)));
        }
    }

    fn compassCard(s: *State, c: *ui.Context, spot: parking.Spot) void {
        const distance: ?f32 = if (s.fix) |f| @floatCast(parking.metersBetween(f.lat, f.lon, spot.lat, spot.lon)) else null;
        const bearing: f32 = if (s.fix) |f| @floatCast(parking.bearingFrom(f.lat, f.lon, spot.lat, spot.lon)) else 0;
        const row = ui.div(c).row().wFull().itemsCenter().gap(16).px(4);
        defer row.end();
        const cv = ui.canvas(c, .{ .width = .{ .px = 132 }, .height = .{ .px = 132 } });
        draw.compass(cv, bearing, s.heading_deg, distance);
        {
            const words = ui.div(c).column().grow().gap(3);
            defer words.end();
            if (distance) |d| {
                ui.text(c, if (d >= 1000) c.print("{d:.1} km", .{d / 1000}) else c.print("{d:.0} m", .{d}), .{ .size = 26, .weight = .bold, .color = ink, .tabular = true });
                ui.text(c, c.print("head {d:.0}\u{00b0}", .{bearing}), .{ .size = 13, .color = muted });
            } else {
                ui.text(c, "No fix yet", .{ .size = 20, .weight = .bold, .color = ink });
                ui.text(c, "I'll point once I see you.", .{ .size = 13, .color = muted });
            }
            if (s.fix) |f| {
                ui.text(c, c.print("{d:.4}, {d:.4} · {s}", .{ f.lat, f.lon, age(c, f.at) }), .{ .size = 11, .color = faint, .tabular = true });
            }
        }
    }

    fn spotActions(s: *State, c: *ui.Context, spot: parking.Spot) void {
        const row = ui.div(c).row().wFull().gap(10);
        defer row.end();
        if (pill(c, "Walk back", accent, ink)) s.openMaps(c, spot);
        if (pill(c, "I'm back", ink.alpha(0.07), ink)) s.clearSpot();
    }

    fn noteScreen(s: *State, c: *ui.Context) void {
        {
            const head = ui.div(c).column().wFull().gap(4);
            defer head.end();
            ui.text(c, "Where is it?", .{ .size = 24, .weight = .bold, .color = ink });
            ui.text(c, "Tap the level, or type it. Section and pillar can follow.", .{ .size = 13, .color = muted, .wrap = true });
        }
        {
            const box = ui.div(c).row().wFull().itemsCenter().gap(10).px(14).h(54).rounded(16).bg(card_bg).border(ink.alpha(0.12));
            defer box.end();
            _ = ui.textField(c, &s.note, .{
                .placeholder = "B2 · section 44 · pillar D",
                .width = .fill,
                .bare = true,
                .size = 16,
                .color = ink,
            });
        }
        // B/L/P tabs over a 1..30 grid: every garage level is one tap, and the
        // grid is always five rows, so it never grows with the building.
        const prefixes = [_][]const u8{ "B", "L", "P" };
        {
            const tabs = ui.div(c).row().wFull().gap(8);
            defer tabs.end();
            for (prefixes, 0..) |prefix, i| {
                ui.key(c, prefix);
                const on = s.prefix == @as(u8, @intCast(i));
                const tab = ui.div(c).h(36).px(26).roundedFull().bg(if (on) accent else card_bg).border(ink.alpha(0.12)).center().control();
                defer tab.end();
                ui.text(c, prefix, .{ .size = 15, .weight = .bold, .color = ink });
                if (tab.clicked()) s.prefix = @intCast(i);
            }
        }
        const level = parking.levelOf(s.note.text());
        var row_i: u8 = 0;
        while (row_i < 5) : (row_i += 1) {
            const row = ui.div(c).row().wFull().gap(6);
            defer row.end();
            var col: u8 = 1;
            while (col <= 6) : (col += 1) {
                const n = row_i * 6 + col;
                var key_buf: [8]u8 = undefined;
                const key = std.fmt.bufPrint(&key_buf, "{s}{d}", .{ prefixes[s.prefix], n }) catch continue;
                ui.key(c, key);
                const on = if (level) |l| std.mem.eql(u8, l, key) else false;
                const cell = ui.div(c).grow().h(34).rounded(10).bg(if (on) accent else card_bg).border(ink.alpha(0.10)).center().control();
                defer cell.end();
                var text_buf: [4]u8 = undefined;
                ui.text(c, std.fmt.bufPrint(&text_buf, "{d}", .{n}) catch "", .{ .size = 13, .weight = .semibold, .color = ink });
                if (cell.clicked()) s.pickLevel(n);
            }
        }
        if (widePill(c, "Keep this level", accent, ink)) {
            s.saveNote();
        }
    }

    /// Put B/L/P + number at the front of the note, keeping any " · section" tail.
    fn pickLevel(s: *State, n: u8) void {
        const prefixes = [_][]const u8{ "B", "L", "P" };
        const current = s.note.text();
        const tail = if (std.mem.indexOf(u8, current, " ·")) |i| current[i..] else "";
        var buf: [64]u8 = undefined;
        const text = std.fmt.bufPrint(&buf, "{s}{d}{s}", .{ prefixes[s.prefix], n, tail }) catch return;
        s.note.set(text);
        nanoui.haptics.selection();
    }

    fn historyScreen(s: *State, c: *ui.Context) void {
        s.section(c, "Every spot", "");
        if (s.store.history.items.len == 0) {
            ui.text(c, "Nothing here yet. Past spots land here when you leave them.", .{ .size = 14, .color = muted, .wrap = true });
            return;
        }
        for (s.store.history.items, 0..) |spot, i| {
            ui.key(c, c.print("past-{d}", .{i}));
            s.historyRow(c, spot);
        }
    }

    fn historyRow(s: *State, c: *ui.Context, spot: parking.Spot) void {
        const card = ui.div(c).row().wFull().itemsCenter().gap(12).p(14).rounded(16).bg(card_bg).border(ink.alpha(0.06)).control();
        defer card.end();
        const sticker = garageColor(spot);
        ui.div(c).w(10).h(34).roundedFull().bg(sticker).end();
        {
            const words = ui.div(c).column().grow().gap(1);
            defer words.end();
            ui.text(c, if (spot.note.len > 0) spot.note else "No level noted", .{ .size = 15, .weight = .semibold, .color = ink, .truncate = .ellipsis });
            ui.text(c, c.print("{s} · {s}", .{ clock(c, spot.at_ms), age(c, spot.at_ms) }), .{ .size = 12, .color = muted });
        }
        ui.icon(c, "chevron.right", .{ .size = 14, .color = faint });
        if (card.clicked()) s.openMaps(c, spot);
    }

    fn settingsScreen(s: *State, c: *ui.Context) void {
        s.section(c, "Your car", "");
        {
            const card = ui.div(c).column().wFull().gap(10).p(16).rounded(18).bg(card_bg).border(ink.alpha(0.08));
            defer card.end();
            const row = ui.div(c).row().wFull().itemsCenter().gap(10);
            defer row.end();
            {
                const words = ui.div(c).column().grow().gap(2);
                defer words.end();
                ui.text(c, if (s.car_name.len > 0) s.car_name else "No car chosen", .{ .size = 16, .weight = .semibold, .color = ink });
                ui.text(c, if (s.car_mac.len > 0) s.car_mac else "I listen for its Bluetooth leaving.", .{ .size = 12, .color = muted });
            }
            if (pillTight(c, "Change", ink.alpha(0.07), ink)) s.chooseCar();
        }

        s.section(c, "Permissions", "");
        {
            const card = ui.div(c).column().wFull().gap(2).p(6).rounded(18).bg(card_bg).border(ink.alpha(0.08));
            defer card.end();
            if (permissionRow(c, "Location", s.perm_location)) s.grantNext();
            if (permissionRow(c, "Background location", s.perm_background)) s.backgroundLocation();
            if (permissionRow(c, "Bluetooth", s.perm_bt)) s.grantNext();
            if (permissionRow(c, "Notifications", s.perm_notif)) s.grantNext();
        }

        s.section(c, "How it works", "");
        {
            const card = ui.div(c).column().wFull().gap(8).p(16).rounded(18).bg(card_bg).border(ink.alpha(0.08));
            defer card.end();
            for ([_][]const u8{
                "Your car's Bluetooth going away is the moment you parked.",
                "I save where the phone is, and ask for the level while you remember it.",
                "The spot stays on your lock screen until you come back or the car does.",
            }) |line| {
                const r = ui.div(c).row().wFull().gap(10).itemsStart();
                defer r.end();
                ui.div(c).w(6).h(6).roundedFull().bg(accent_deep).offset(0, 7).end();
                ui.text(c, line, .{ .size = 13, .color = muted, .wrap = true });
            }
        }
        ui.text(c, "Made with nanoui and Zig.", .{ .size = 12, .color = faint });
    }

    fn section(s: *State, c: *ui.Context, title: []const u8, action: []const u8) void {
        const row = ui.div(c).row().wFull().itemsCenter().pt(6);
        defer row.end();
        ui.text(c, title, .{ .size = 15, .weight = .bold, .color = ink });
        ui.spacer(c);
        if (action.len > 0) {
            const a = ui.div(c).px(8).py(4).roundedFull().bg(ink.alpha(0.05)).control();
            defer a.end();
            ui.text(c, action, .{ .size = 12, .weight = .semibold, .color = muted });
            if (a.clicked()) s.screen = .history;
        }
    }
};

fn pill(c: *ui.Context, label: []const u8, bg: ui.Color, fg: ui.Color) bool {
    const b = ui.div(c).grow().h(46).roundedFull().bg(bg).center().control();
    defer b.end();
    ui.text(c, label, .{ .size = 15, .weight = .semibold, .color = fg });
    return b.clicked();
}

fn widePill(c: *ui.Context, label: []const u8, bg: ui.Color, fg: ui.Color) bool {
    const row = ui.div(c).row().wFull();
    defer row.end();
    return pill(c, label, bg, fg);
}

fn pillTight(c: *ui.Context, label: []const u8, bg: ui.Color, fg: ui.Color) bool {
    const b = ui.div(c).px(14).h(34).roundedFull().bg(bg).center().control();
    defer b.end();
    ui.text(c, label, .{ .size = 13, .weight = .semibold, .color = fg });
    return b.clicked();
}

/// One line of the permissions card: a tick or a dot, its name, and whether
/// tapping it should ask for something.
fn permissionRow(c: *ui.Context, label: []const u8, granted: bool) bool {
    const row = ui.div(c).row().wFull().itemsCenter().gap(12).px(12).h(48).rounded(12).control();
    defer row.end();
    if (granted) {
        ui.div(c).w(20).h(20).roundedFull().bg(mint).center().end();
        ui.icon(c, "checkmark", .{ .size = 11, .weight = .bold, .color = ink });
    } else {
        ui.div(c).w(20).h(20).roundedFull().border(faint).borderW(1.5).end();
    }
    ui.text(c, label, .{ .size = 15, .color = ink });
    ui.spacer(c);
    ui.text(c, if (granted) "Allowed" else "Grant", .{ .size = 13, .weight = .semibold, .color = if (granted) muted else ink });
    ui.icon(c, "chevron.right", .{ .size = 13, .color = faint });
    return row.clicked() and !granted;
}

fn garageColor(spot: parking.Spot) ui.Color {
    const palette = [_]ui.Color{
        ui.Color.hex(0x9fc4ae), ui.Color.hex(0xf3b6b0), ui.Color.hex(0xf2c230),
        ui.Color.hex(0xa9b8e8), ui.Color.hex(0xd9b8e8), ui.Color.hex(0xe8c9a9),
    };
    const a: u64 = @bitCast(@as(f64, spot.lat) + 90);
    const b: u64 = @bitCast(@as(f64, spot.lon) + 180);
    return palette[(a ^ b) % palette.len];
}

fn clock(c: *ui.Context, at_ms: i64) []const u8 {
    const tz = tzMinutes();
    const local = @divTrunc(at_ms, 1000) + @as(i64, tz) * 60;
    const secs: u64 = @intCast(@max(0, local));
    const es = std.time.epoch.EpochSeconds{ .secs = secs };
    const day = es.getDaySeconds();
    return c.print("{d:0>2}:{d:0>2}", .{ day.getHoursIntoDay(), day.getMinutesIntoHour() });
}

/// Set from the app each second, so the clock formatter can stay a plain
/// function.
var tz_holder: i32 = 0;

fn tzMinutes() i32 {
    return tz_holder;
}

fn age(c: *ui.Context, at_ms: i64) []const u8 {
    const now = clock_ms.nowMs();
    const d = @max(0, now - at_ms);
    const min = @divTrunc(d, 60_000);
    if (min < 1) return "just now";
    if (min < 60) return c.print("{d} min ago", .{min});
    const hours = @divTrunc(min, 60);
    if (hours < 24) return if (min % 60 == 0) c.print("{d}h ago", .{hours}) else c.print("{d}h {d}m ago", .{ hours, min % 60 });
    const days = @divTrunc(hours, 24);
    return c.print("{d}d ago", .{days});
}

/// The app's timer: platform facts in, and a redraw so the compass and the
/// ticket follow along.
pub fn tick(ctx: ?*anyopaque) callconv(.c) void {
    const s: *State = @ptrCast(@alignCast(ctx orelse return));
    s.refresh();
    if (s.window) |w| w.redraw();
    nanoui.App.after(1000, s, tick);
}
