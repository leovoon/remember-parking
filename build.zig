const std = @import("std");

/// The app's own manifest components: nanoui's builder declares its activity
/// and nothing else, and Android only wakes components the manifest names.
const receiver_xml =
    \\    <receiver android:name="dev.leovoon.rememberparking.ParkingReceiver" android:exported="true">
    \\      <intent-filter>
    \\        <action android:name="android.bluetooth.device.action.ACL_CONNECTED"/>
    \\        <action android:name="android.bluetooth.device.action.ACL_DISCONNECTED"/>
    \\      </intent-filter>
    \\    </receiver>
    \\
;

const permissions = [_][]const u8{
    "android.permission.ACCESS_FINE_LOCATION",
    "android.permission.ACCESS_COARSE_LOCATION",
    "android.permission.ACCESS_BACKGROUND_LOCATION",
    "android.permission.BLUETOOTH_CONNECT",
    "android.permission.BLUETOOTH",
    "android.permission.POST_NOTIFICATIONS",
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const filters = b.option([]const []const u8, "test-filter", "Run only the tests whose names contain this") orelse &.{};

    const nanoui_pkg = @import("nanoui");
    const nanoui_dep = b.dependency("nanoui", .{ .target = target, .optimize = optimize });
    const nanoui = nanoui_dep.module("nanoui");

    const root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "nanoui", .module = nanoui }},
    });

    if (target.result.abi.isAndroid()) {
        const lib = nanoui_pkg.android.library(b, .{
            .name = "rememberparking",
            .root_module = root_module,
            .nanoui = nanoui,
        });
        const opts: nanoui_pkg.android.Options = .{
            .name = "Remember Parking",
            .id = "dev.leovoon.rememberparking",
            .permissions = &permissions,
            .application_extra = receiver_xml,
            .icon = b.path("icon.png"),
            .activity = .{
                .name = "dev.leovoon.rememberparking.MainActivity",
                .source = b.path("java/dev/leovoon/rememberparking/MainActivity.java"),
                .sources = &.{b.path("java/dev/leovoon/rememberparking/ParkingReceiver.java")},
            },
        };
        const apk = nanoui_pkg.android.apk(b, lib, opts);
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(apk, .prefix, "android/RememberParking.apk").step);
        const run = nanoui_pkg.android.runOnDevice(b, apk, opts, nanoui_dep.path("."));
        run.addPassthruArgs();
        b.step("run", "Install and run Remember Parking on the device adb sees").dependOn(&run.step);
    } else {
        const exe = b.addExecutable(.{ .name = "remember-parking", .root_module = root_module });
        b.installArtifact(exe);
        const run = b.addRunArtifact(exe);
        run.addPassthruArgs();
        b.step("run", "Run Remember Parking (opens its window)").dependOn(&run.step);
    }

    // The parking record and its rules: pure Zig, no window, no Android.
    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tests.zig"),
            .target = target,
            .optimize = optimize,
        }),
        .filters = filters,
    });
    b.step("test", "Run the tests").dependOn(&b.addRunArtifact(tests).step);
}
