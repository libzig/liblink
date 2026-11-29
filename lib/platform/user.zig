const std = @import("std");
const c = std.c;
const compat = @import("../compat.zig");

pub const UserAccount = struct {
    allocator: std.mem.Allocator,
    username_z: [:0]u8,
    home_z: [:0]u8,
    shell_z: [:0]u8,
    uid: std.posix.uid_t,
    gid: std.posix.gid_t,

    pub fn deinit(self: *UserAccount) void {
        self.allocator.free(self.username_z);
        self.allocator.free(self.home_z);
        self.allocator.free(self.shell_z);
    }
};

pub fn lookup(allocator: std.mem.Allocator, username: []const u8) !UserAccount {
    const username_z = try allocator.dupeSentinel(u8, username, 0);
    errdefer allocator.free(username_z);

    const pw_ptr = c.getpwnam(username_z.ptr) orelse return error.UserNotFound;
    const pw = pw_ptr.*;

    const dir_ptr = pw.dir orelse return error.InvalidUserRecord;
    const shell_ptr = pw.shell orelse return error.InvalidUserRecord;

    const home_z = try allocator.dupeSentinel(u8, std.mem.span(dir_ptr), 0);
    errdefer allocator.free(home_z);
    const shell_z = try allocator.dupeSentinel(u8, std.mem.span(shell_ptr), 0);
    errdefer allocator.free(shell_z);

    return .{
        .allocator = allocator,
        .username_z = username_z,
        .home_z = home_z,
        .shell_z = shell_z,
        .uid = pw.uid,
        .gid = pw.gid,
    };
}

pub fn applyIdentity(account: *const UserAccount) !void {
    try applyIdentityRaw(account.username_z.ptr, account.uid, account.gid);
}

pub fn applyIdentityRaw(username_z: [*:0]const u8, uid: std.posix.uid_t, gid: std.posix.gid_t) !void {
    if (compat.initgroups(username_z, gid) != 0) {
        return error.InitGroupsFailed;
    }
    try compat.setregid(gid, gid);
    try compat.setreuid(uid, uid);
}

pub fn runCommandAsUser(
    allocator: std.mem.Allocator,
    account: *const UserAccount,
    command: []const u8,
    max_output_bytes: usize,
) !std.process.RunResult {
    const argv = [_][]const u8{ account.shell_z, "-c", command };
    const io = compat.io();

    var child = try std.process.spawn(io, .{
        .argv = &argv,
        .cwd = .{ .path = account.home_z },
        .stdin = .ignore,
        .stdout = .pipe,
        .stderr = .pipe,
        .uid = if (compat.getuid() == 0) account.uid else null,
        .gid = if (compat.getuid() == 0) account.gid else null,
    });
    errdefer child.kill(io);

    var multi_reader_buffer: std.Io.File.MultiReader.Buffer(2) = undefined;
    var multi_reader: std.Io.File.MultiReader = undefined;
    multi_reader.init(allocator, io, multi_reader_buffer.toStreams(), &.{ child.stdout.?, child.stderr.? });
    defer multi_reader.deinit();

    const stdout_reader = multi_reader.reader(0);
    const stderr_reader = multi_reader.reader(1);

    while (multi_reader.fill(64, .none)) |_| {
        if (stdout_reader.buffered().len > max_output_bytes) return error.StreamTooLong;
        if (stderr_reader.buffered().len > max_output_bytes) return error.StreamTooLong;
    } else |err| switch (err) {
        error.EndOfStream => {},
        else => |e| return e,
    }

    try multi_reader.checkAnyError();

    const stdout_slice = try multi_reader.toOwnedSlice(0);
    errdefer allocator.free(stdout_slice);
    const stderr_slice = try multi_reader.toOwnedSlice(1);
    errdefer allocator.free(stderr_slice);

    return .{
        .term = try child.wait(io),
        .stdout = stdout_slice,
        .stderr = stderr_slice,
    };
}

test "lookup rejects unknown user" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(error.UserNotFound, lookup(allocator, "__liblink_user_does_not_exist__"));
}

test "runCommandAsUser executes command in account shell" {
    const allocator = std.testing.allocator;
    const username_owned = compat.getEnvVarOwned(allocator, "USER") catch null;
    defer if (username_owned) |u| allocator.free(u);
    const username = username_owned orelse "root";

    var account = try lookup(allocator, username);
    defer account.deinit();

    const result = try runCommandAsUser(allocator, &account, "printf test-ok", 1024);
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);

    try std.testing.expectEqualStrings("test-ok", result.stdout);
    try std.testing.expectEqual(@as(usize, 0), result.stderr.len);
}
