//! The app's own drawing: the harp seal mascot, the compass, and the small
//! decorations on the ticket. Everything is nanoui's canvas, so it renders
//! the same on Android and in the tests.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;

pub const cream = ui.Color.hex(0xfffdf7);
pub const seal_ink = ui.Color.hex(0x2b2a27);
pub const pink = ui.Color.hex(0xf3b6b0);
pub const accent = ui.Color.hex(0xd2f7f7);
pub const accent_deep = ui.Color.hex(0x8fc9d4);

pub const Mood = enum { sleeping, content, happy, worried };

fn ellipse(cv: *ui.Canvas, cx: f32, cy: f32, rx: f32, ry: f32, color: ui.Color) void {
    var pts: [40]ui.Point = undefined;
    for (&pts, 0..) |*p, i| {
        const a = 2 * std.math.pi * @as(f32, @floatFromInt(i)) / @as(f32, pts.len);
        p.* = .{ .x = cx + rx * @cos(a), .y = cy + ry * @sin(a) };
    }
    cv.fill(&pts, color);
}

fn dot(cv: *ui.Canvas, x: f32, y: f32, r: f32, color: ui.Color) void {
    cv.circle(.{ .x = x, .y = y }, r, color);
}

/// A small arc of points, for a mouth or a closed eye.
fn curve(cv: *ui.Canvas, x: f32, y: f32, w: f32, h: f32, color: ui.Color) void {
    var pts: [9]ui.Point = undefined;
    for (&pts, 0..) |*p, i| {
        const t = @as(f32, @floatFromInt(i)) / @as(f32, pts.len - 1);
        p.* = .{ .x = x - w / 2 + w * t, .y = y + h * @sin(t * std.math.pi) };
    }
    cv.polyline(&pts, .{ .width = 2, .color = color });
}

/// The harp seal, in a 220 by 140 box. Mood changes the eyes, the brows and
/// the little z's; the black harp on the back is the seal's own, and the
/// pale blue beanie is the app's accent.
pub fn seal(cv: *ui.Canvas, mood: Mood) void {
    const ink = seal_ink;
    ellipse(cv, 110, 124, 64, 7, ink.alpha(0.07));

    // Tail: a fan of two rounded flippers.
    ellipse(cv, 34, 78, 24, 9, cream);
    ellipse(cv, 30, 94, 22, 8, cream);

    // Body: three ellipses tapering from the tail to the chest.
    ellipse(cv, 94, 90, 52, 34, cream);
    ellipse(cv, 122, 86, 40, 29, cream);
    ellipse(cv, 142, 80, 26, 24, cream);

    // Flippers.
    ellipse(cv, 98, 112, 16, 7, cream.mix(ink, 0.06));
    ellipse(cv, 134, 108, 12, 5.5, cream.mix(ink, 0.06));

    // Head.
    ellipse(cv, 160, 60, 28, 26, cream);
    // Snout and nose.
    ellipse(cv, 178, 68, 15, 10, cream);
    ellipse(cv, 186, 64, 4.4, 3.2, ink);
    curve(cv, 181, 71, 10, 3, ink.alpha(0.7));

    // Cheek and whiskers.
    dot(cv, 163, 72, 4.5, pink.alpha(0.55));
    cv.polyline(&.{ .{ .x = 189, .y = 69 }, .{ .x = 202, .y = 65 } }, .{ .width = 1.2, .color = ink.alpha(0.4) });
    cv.polyline(&.{ .{ .x = 190, .y = 72 }, .{ .x = 203, .y = 73 } }, .{ .width = 1.2, .color = ink.alpha(0.4) });
    cv.polyline(&.{ .{ .x = 189, .y = 75 }, .{ .x = 201, .y = 80 } }, .{ .width = 1.2, .color = ink.alpha(0.4) });

    // Eyes: the mood is mostly here.
    const eye_l = ui.Point{ .x = 154, .y = 57 };
    const eye_r = ui.Point{ .x = 171, .y = 56 };
    switch (mood) {
        .sleeping => {
            curve(cv, eye_l.x, eye_l.y, 10, 2.5, ink);
            curve(cv, eye_r.x, eye_r.y, 10, 2.5, ink);
            // Two little z's.
            cv.polyline(&.{ .{ .x = 188, .y = 26 }, .{ .x = 198, .y = 26 }, .{ .x = 188, .y = 36 }, .{ .x = 198, .y = 36 } }, .{ .width = 2, .color = ink.alpha(0.4) });
            cv.polyline(&.{ .{ .x = 202, .y = 16 }, .{ .x = 209, .y = 16 }, .{ .x = 202, .y = 23 }, .{ .x = 209, .y = 23 } }, .{ .width = 1.5, .color = ink.alpha(0.3) });
        },
        .happy => {
            curve(cv, eye_l.x, eye_l.y - 2, 10, -3, ink);
            curve(cv, eye_r.x, eye_r.y - 2, 10, -3, ink);
        },
        .content, .worried => {
            dot(cv, eye_l.x, eye_l.y, 3.2, ink);
            dot(cv, eye_r.x, eye_r.y, 3.2, ink);
            dot(cv, eye_l.x - 0.9, eye_l.y - 1.1, 1.1, cream);
            dot(cv, eye_r.x - 0.9, eye_r.y - 1.1, 1.1, cream);
            if (mood == .worried) {
                cv.polyline(&.{ .{ .x = 148, .y = 50 }, .{ .x = 158, .y = 52 } }, .{ .width = 2, .color = ink.alpha(0.8) });
                cv.polyline(&.{ .{ .x = 167, .y = 51 }, .{ .x = 176, .y = 49 } }, .{ .width = 2, .color = ink.alpha(0.8) });
            }
        },
    }

    // The scarf: the accent band, a deeper tail, and an edge so it reads on cream.
    _ = cv.fill(&.{ .{ .x = 132, .y = 78 }, .{ .x = 156, .y = 84 }, .{ .x = 152, .y = 93 }, .{ .x = 128, .y = 87 } }, accent);
    cv.line(.{ .x = 133, .y = 87 }, .{ .x = 127, .y = 100 }, .{ .width = 6, .color = accent_deep });
    dot(cv, 127, 100, 3, accent_deep);
    cv.polyline(&.{ .{ .x = 128, .y = 87 }, .{ .x = 132, .y = 78 }, .{ .x = 156, .y = 84 }, .{ .x = 152, .y = 93 } }, .{ .width = 1.5, .color = accent_deep });

    // A small beanie that hugs the curve of the head, worn to one side.
    arcBand(cv, 160, 60, 30.5, 28.5, 3.35, 4.55, 3.6, accent);
    arcBand(cv, 160, 60, 32.5, 30.5, 3.12, 3.5, 2.2, accent.mix(ink, 0.10));
    dot(cv, 147, 30, 3.4, accent);
    dot(cv, 147.5, 29.5, 1.3, accent.mix(cream, 0.6));
}

/// A smooth band laid along an ellipse from `a0` to `a1`: overlapping dots,
/// so it bends with the head instead of floating over it.
fn arcBand(cv: *ui.Canvas, cx: f32, cy: f32, rx: f32, ry: f32, a0: f32, a1: f32, thickness: f32, color: ui.Color) void {
    var i: usize = 0;
    while (i <= 28) : (i += 1) {
        const a = a0 + (a1 - a0) * @as(f32, @floatFromInt(i)) / 28;
        dot(cv, cx + rx * @cos(a), cy + ry * @sin(a), thickness, color);
    }
}

/// A compass: the ring, its ticks, the arrow at `bearing` (degrees from
/// north) turned by the phone's `heading`, and a trail of footprints that
/// fills in as `distance_m` shrinks. Drawn in whatever box it is given.
pub fn compass(cv: *ui.Canvas, bearing: f32, heading: f32, distance_m: ?f32) void {
    const k = @min(cv.size.w, cv.size.h) / 220;
    if (k <= 0) return;
    const center = ui.Point{ .x = cv.size.w / 2, .y = cv.size.h / 2 };
    const r: f32 = 88 * k;
    cv.ring(center, r, 1.5, seal_ink.alpha(0.12));
    var i: usize = 0;
    while (i < 60) : (i += 1) {
        const a = std.math.pi * 2 * @as(f32, @floatFromInt(i)) / 60;
        const cardinal = i % 15 == 0;
        const base_len: f32 = if (cardinal) 9 else if (i % 5 == 0) 6 else 3;
        const len = base_len * k;
        const c = if (i == 0) accent_deep else seal_ink.alpha(if (cardinal) 0.35 else 0.15);
        const dir = ui.Point{ .x = @sin(a), .y = -@cos(a) };
        cv.line(.{ .x = center.x + dir.x * (r - len), .y = center.y + dir.y * (r - len) }, .{ .x = center.x + dir.x * r, .y = center.y + dir.y * r }, .{ .width = if (cardinal) 2 else 1, .color = c });
    }
    const has = distance_m != null;
    const a = std.math.degreesToRadians(bearing - heading);
    const dir = ui.Point{ .x = @sin(a), .y = -@cos(a) };
    const side = ui.Point{ .x = -dir.y, .y = dir.x };
    const color = if (has) seal_ink else seal_ink.alpha(0.25);

    // The trail: footprints from the middle out, more of them the closer you are.
    const progress: f32 = if (distance_m) |d| std.math.clamp(1 - d / 400, 0, 1) else 0;
    var f: usize = 0;
    while (f < 6) : (f += 1) {
        const t = (30 + @as(f32, @floatFromInt(f)) * 8.5) * k;
        const on = @as(f32, @floatFromInt(f)) / 6 < progress;
        const p = ui.Point{ .x = center.x + dir.x * t + side.x * (if (f % 2 == 0) 4 * k else -4 * k), .y = center.y + dir.y * t + side.y * (if (f % 2 == 0) 4 * k else -4 * k) };
        if (on) dot(cv, p.x, p.y, 2.4 * k, accent_deep) else cv.ring(p, 2.2 * k, 1, seal_ink.alpha(0.22));
    }

    // The arrow.
    cv.line(center, .{ .x = center.x + dir.x * 62 * k, .y = center.y + dir.y * 62 * k }, .{ .width = 5 * k, .color = color });
    const tip = ui.Point{ .x = center.x + dir.x * 80 * k, .y = center.y + dir.y * 80 * k };
    const base = ui.Point{ .x = center.x + dir.x * 60 * k, .y = center.y + dir.y * 60 * k };
    cv.triangle(tip, .{ .x = base.x + side.x * 10 * k, .y = base.y + side.y * 10 * k }, .{ .x = base.x - side.x * 10 * k, .y = base.y - side.y * 10 * k }, color, 0);
    dot(cv, center.x, center.y, 5 * k, seal_ink);
    dot(cv, center.x, center.y, 2.2 * k, cream);
}

/// The dashed tear line on the ticket.
pub fn tearLine(cv: *ui.Canvas) void {
    const w = cv.size.w;
    if (w <= 0) return;
    cv.line(.{ .x = 0, .y = 1 }, .{ .x = w, .y = 1 }, .{ .width = 1, .color = seal_ink.alpha(0.18), .dash = .{ 4, 4 } });
}

/// The little barcode at the ticket's foot: deterministic bars from a seed.
pub fn barcode(cv: *ui.Canvas, seed: u64) void {
    const h = cv.size.h;
    if (h <= 0) return;
    var x: f32 = 0;
    var s = seed | 1;
    var i: usize = 0;
    while (i < 32) : (i += 1) {
        s = s *% 6364136223846793005 +% 1442695040888963407;
        const wide = (s >> 33) & 1 == 1;
        const w: f32 = if (wide) 3 else 1.4;
        cv.rect(.{ .x = x, .y = 0, .w = w, .h = h }, seal_ink.alpha(0.65), 0);
        x += w + 2.2;
    }
}
