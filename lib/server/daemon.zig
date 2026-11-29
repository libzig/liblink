const std = @import("std");
const compat = @import("../compat.zig");

pub fn pidFilePath(allocator: std.mem.Allocator) ![]u8 {
    const uid = compat.getuid();
    const runtime_dir = compat.getEnvVarOwned(allocator, "XDG_RUNTIME_DIR") catch |err| switch (err) {
        error.EnvironmentVariableNotFound => null,
        else => return err,
    };
    defer if (runtime_dir) |dir| allocator.free(dir);

    if (runtime_dir) |dir| {
        return std.fmt.allocPrint(allocator, "{s}/liblink-server-{}.pid", .{ dir, uid });
    }
    return std.fmt.allocPrint(allocator, "/tmp/liblink-server-{}.pid", .{uid});
}

pub fn writePidFile(allocator: std.mem.Allocator, pid: std.posix.pid_t) !void {
    const pid_file = try pidFilePath(allocator);
    defer allocator.free(pid_file);

    const file = try compat.createFile(pid_file, .{ .truncate = true, .permissions = .fromMode(0o600) });
    defer compat.closeFile(file);

    var buffer: [32]u8 = undefined;
    const pid_text = try std.fmt.bufPrint(&buffer, "{}\n", .{pid});
    try compat.fileWriteAll(file, pid_text);
}

fn validatePidFile(path: []const u8, allocator: std.mem.Allocator) !void {
    const path_z = try allocator.dupeSentinel(u8, path, 0);
    defer allocator.free(path_z);

    const fd = compat.openZ(path_z.ptr, .{ .ACCMODE = .RDONLY, .NOFOLLOW = true, .CLOEXEC = true }, 0) catch return error.FileNotFound;
    defer compat.closeFd(fd);

    const st = compat.fstatFd(fd) catch return error.FileNotFound;

    if (st.uid != compat.getuid()) {
        return error.InvalidPidFileOwner;
    }

    if ((st.mode & 0o022) != 0) {
        return error.InsecurePidFilePermissions;
    }
}

pub fn readPidFile(allocator: std.mem.Allocator) !std.posix.pid_t {
    const pid_file = try pidFilePath(allocator);
    defer allocator.free(pid_file);

    try validatePidFile(pid_file, allocator);

    const file = try compat.openFile(pid_file, .{});
    defer compat.closeFile(file);

    const content = try compat.fileReadToEndAlloc(file, allocator, 64);
    defer allocator.free(content);

    const trimmed = std.mem.trim(u8, content, &std.ascii.whitespace);
    return try std.fmt.parseInt(std.posix.pid_t, trimmed, 10);
}

pub fn removePidFile(allocator: std.mem.Allocator) void {
    const pid_file = pidFilePath(allocator) catch return;
    defer allocator.free(pid_file);
    compat.deleteFile(pid_file) catch {};
}

pub fn processAlive(pid: std.posix.pid_t) bool {
    compat.killRaw(pid, 0) catch |err| {
        return err == error.PermissionDenied;
    };
    return true;
}

test "pidFilePath includes uid-specific filename" {
    const allocator = std.testing.allocator;
    const uid = compat.getuid();

    const path = try pidFilePath(allocator);
    defer allocator.free(path);

    var expected_tail: [64]u8 = undefined;
    const tail = try std.fmt.bufPrint(&expected_tail, "liblink-server-{}.pid", .{uid});
    try std.testing.expect(std.mem.endsWith(u8, path, tail));
}

test "processAlive returns true for current process" {
    try std.testing.expect(processAlive(compat.getpid()));
}
