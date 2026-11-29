const std = @import("std");
const posix = std.posix;
const compat = @import("../compat.zig");
const user = @import("user.zig");
const ttymodes = @import("../protocol/ttymodes.zig");

extern "c" fn grantpt(fd: c_int) c_int;
extern "c" fn unlockpt(fd: c_int) c_int;
extern "c" fn ptsname(fd: c_int) [*:0]const u8;
extern "c" fn tcgetpgrp(fd: c_int) c_int;
extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;

/// PTY (Pseudo-Terminal) for shell sessions
pub const Pty = struct {
    master_fd: posix.fd_t,
    slave_path: []const u8,
    allocator: std.mem.Allocator,

    const Self = @This();

    pub fn create(allocator: std.mem.Allocator) !Self {
        const master_fd = try compat.open(
            "/dev/ptmx",
            .{ .ACCMODE = .RDWR, .NOCTTY = true },
            0,
        );
        errdefer compat.closeFd(master_fd);

        if (grantpt(master_fd) != 0) {
            return error.GrantPtFailed;
        }

        if (unlockpt(master_fd) != 0) {
            return error.UnlockPtFailed;
        }

        const slave_name_ptr = ptsname(master_fd);
        const slave_name = std.mem.span(slave_name_ptr);
        const slave_path = try allocator.dupe(u8, slave_name);
        errdefer allocator.free(slave_path);

        return Self{
            .master_fd = master_fd,
            .slave_path = slave_path,
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *Self) void {
        compat.closeFd(self.master_fd);
        self.allocator.free(self.slave_path);
    }

    pub fn read(self: *Self, buffer: []u8) !usize {
        return compat.readFd(self.master_fd, buffer);
    }

    pub fn write(self: *Self, data: []const u8) !usize {
        return compat.writeFd(self.master_fd, data);
    }

    pub fn setWindowSize(self: *Self, rows: u16, cols: u16) !void {
        const winsize = posix.winsize{
            .row = rows,
            .col = cols,
            .xpixel = 0,
            .ypixel = 0,
        };

        const TIOCSWINSZ = 0x5414;
        const result = compat.ioctlRaw(self.master_fd, TIOCSWINSZ, @intFromPtr(&winsize));
        if (result != 0) {
            return error.IoctlFailed;
        }

        const pgrp = tcgetpgrp(self.master_fd);
        if (pgrp > 0) {
            compat.killRaw(-pgrp, @intFromEnum(std.posix.SIG.WINCH)) catch {};
        }
    }
};

pub const ShellEnv = struct {
    term: [*:0]const u8 = "xterm-256color",
    home: [*:0]const u8,
    shell: [*:0]const u8,
    user: [*:0]const u8,
    logname: [*:0]const u8,
    lang: ?[*:0]const u8 = null,
    lc_all: ?[*:0]const u8 = null,
    lc_ctype: ?[*:0]const u8 = null,
    colorterm: ?[*:0]const u8 = null,
    uid: ?std.posix.uid_t = null,
    gid: ?std.posix.gid_t = null,
    modes: ?[]const u8 = null,
};

pub fn spawnShell(pty: *Pty, env: ShellEnv) !posix.pid_t {
    const pid = try compat.fork();

    if (pid == 0) {
        childSetup(pty, env) catch |err| {
            std.debug.print("Child setup failed: {}\n", .{err});
            compat.exitNow(1);
        };
        compat.exitNow(1);
    }

    return pid;
}

fn childSetup(pty: *Pty, env: ShellEnv) !void {
    if (std.c.setsid() < 0) {
        return error.SetsidFailed;
    }

    var slave_fd = try compat.open(
        pty.slave_path,
        .{ .ACCMODE = .RDWR },
        0,
    );

    const TIOCSCTTY = 0x540E;
    if (compat.ioctlRaw(slave_fd, TIOCSCTTY, 0) != 0) {
        compat.closeFd(slave_fd);
        return error.IoctlFailed;
    }

    compat.dup2(slave_fd, 0) catch {
        compat.closeFd(slave_fd);
        return error.DupFailed;
    };
    compat.dup2(slave_fd, 1) catch {
        compat.closeFd(slave_fd);
        return error.DupFailed;
    };
    compat.dup2(slave_fd, 2) catch {
        compat.closeFd(slave_fd);
        return error.DupFailed;
    };

    if (slave_fd > 2) {
        compat.closeFd(slave_fd);
        slave_fd = 0;
    }

    compat.closeFd(pty.master_fd);

    if (env.modes) |modes| {
        ttymodes.applyTerminalModes(slave_fd, modes) catch {};
    }

    if (env.uid != null and env.gid != null) {
        user.applyIdentityRaw(env.user, env.uid.?, env.gid.?) catch {};
    }

    _ = setenv("TERM", env.term, 1);
    _ = setenv("HOME", env.home, 1);
    _ = setenv("SHELL", env.shell, 1);
    _ = setenv("USER", env.user, 1);
    _ = setenv("LOGNAME", env.logname, 1);
    _ = setenv("PATH", "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin", 1);
    if (env.lang) |lang| _ = setenv("LANG", lang, 1);
    if (env.lc_all) |lc_all| _ = setenv("LC_ALL", lc_all, 1);
    if (env.lc_ctype) |lc_ctype| _ = setenv("LC_CTYPE", lc_ctype, 1);
    if (env.colorterm) |colorterm| _ = setenv("COLORTERM", colorterm, 1);

    const shell_path = std.mem.span(env.shell);
    const basename_start = if (std.mem.lastIndexOfScalar(u8, shell_path, '/')) |idx|
        idx + 1
    else
        0;
    const basename = shell_path[basename_start..];

    var login_name_buf: [256]u8 = undefined;
    login_name_buf[0] = '-';
    @memcpy(login_name_buf[1 .. 1 + basename.len], basename);
    login_name_buf[1 + basename.len] = 0;

    const argv = [_:null]?[*:0]const u8{
        @ptrCast(&login_name_buf),
        null,
    };

    return compat.execveZ(env.shell, &argv, @ptrCast(std.c.environ));
}
