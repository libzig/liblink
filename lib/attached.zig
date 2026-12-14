const std = @import("std");
const posix = std.posix;
const linux = std.os.linux;
const libfast_transport = @import("libfast").quic_transport;
const pty_mod = @import("platform/pty.zig");
const compat = @import("compat.zig");

pub const QuicTransport = libfast_transport.QuicTransport;

pub const MsgType = enum(u8) {
    req_exec = 0x01,
    req_pty = 0x02,
    req_cp_put = 0x03,
    req_cp_get = 0x04,
    data = 0x10,
    stderr = 0x11,
    winch = 0x12,
    eof = 0x13,
    exit = 0x14,
    err = 0x15,

    pub fn fromByte(b: u8) ?MsgType {
        return std.enums.fromInt(MsgType, b);
    }
};

pub const Frame = struct {
    msg_type: MsgType,
    payload: []u8,

    pub fn deinit(self: *Frame, allocator: std.mem.Allocator) void {
        allocator.free(self.payload);
    }
};

pub fn sendFrame(transport: *QuicTransport, stream_id: u64, msg_type: MsgType, payload: []const u8) !void {
    if (payload.len > 4 * 1024 * 1024) return error.FrameTooLarge;
    var hdr: [5]u8 = undefined;
    hdr[0] = @intFromEnum(msg_type);
    std.mem.writeInt(u32, hdr[1..5], @intCast(payload.len), .big);
    try transport.sendOnStream(stream_id, &hdr);
    if (payload.len > 0) try transport.sendOnStream(stream_id, payload);
}

pub fn tryPopFrame(allocator: std.mem.Allocator, rx_buf: *std.ArrayList(u8)) !?Frame {
    if (rx_buf.items.len < 5) return null;
    const msg_type = MsgType.fromByte(rx_buf.items[0]) orelse return error.InvalidFrameType;
    const len: usize = std.mem.readInt(u32, rx_buf.items[1..5], .big);
    if (len > 4 * 1024 * 1024) return error.FrameTooLarge;
    if (rx_buf.items.len < 5 + len) return null;

    const payload = try allocator.dupe(u8, rx_buf.items[5 .. 5 + len]);
    const rem = rx_buf.items.len - (5 + len);
    if (rem > 0) {
        std.mem.copyForwards(u8, rx_buf.items[0..rem], rx_buf.items[5 + len ..]);
    }
    rx_buf.items.len = rem;
    return .{ .msg_type = msg_type, .payload = payload };
}

pub fn encodeExecReq(allocator: std.mem.Allocator, cd: []const u8, cmd: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try appendU16Bytes(allocator, &out, cd);
    try appendU32Bytes(allocator, &out, cmd);
    return out.toOwnedSlice(allocator);
}

pub fn decodeExecReq(payload: []const u8) !struct { cd: []const u8, cmd: []const u8 } {
    var pos: usize = 0;
    const cd = try readU16Bytes(payload, &pos);
    const cmd = try readU32Bytes(payload, &pos);
    return .{ .cd = cd, .cmd = cmd };
}

pub fn encodePtyReq(allocator: std.mem.Allocator, rows: u16, cols: u16, term: []const u8, cd: []const u8, cmd: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var rc: [4]u8 = undefined;
    std.mem.writeInt(u16, rc[0..2], rows, .big);
    std.mem.writeInt(u16, rc[2..4], cols, .big);
    try out.appendSlice(allocator, &rc);
    try appendU16Bytes(allocator, &out, term);
    try appendU16Bytes(allocator, &out, cd);
    try appendU32Bytes(allocator, &out, cmd);
    return out.toOwnedSlice(allocator);
}

pub fn decodePtyReq(payload: []const u8) !struct { rows: u16, cols: u16, term: []const u8, cd: []const u8, cmd: []const u8 } {
    if (payload.len < 4) return error.InvalidPayload;
    const rows = std.mem.readInt(u16, payload[0..2], .big);
    const cols = std.mem.readInt(u16, payload[2..4], .big);
    var pos: usize = 4;
    const term = try readU16Bytes(payload, &pos);
    const cd = try readU16Bytes(payload, &pos);
    const cmd = try readU32Bytes(payload, &pos);
    return .{ .rows = rows, .cols = cols, .term = term, .cd = cd, .cmd = cmd };
}

pub fn encodeCpPutReq(allocator: std.mem.Allocator, mode: u32, path: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var mbuf: [4]u8 = undefined;
    std.mem.writeInt(u32, &mbuf, mode, .big);
    try out.appendSlice(allocator, &mbuf);
    try appendU16Bytes(allocator, &out, path);
    return out.toOwnedSlice(allocator);
}

pub fn decodeCpPutReq(payload: []const u8) !struct { mode: u32, path: []const u8 } {
    if (payload.len < 6) return error.InvalidPayload;
    const mode = std.mem.readInt(u32, payload[0..4], .big);
    var pos: usize = 4;
    const path = try readU16Bytes(payload, &pos);
    return .{ .mode = mode, .path = path };
}

pub const SpawnedExec = struct {
    pid: posix.pid_t,
    stdin_fd: posix.fd_t,
    stdout_fd: posix.fd_t,
    stderr_fd: posix.fd_t,
};

pub const SpawnedPty = struct {
    pid: posix.pid_t,
    pty: pty_mod.Pty,
};

pub fn spawnExec(cd: []const u8, cmd: []const u8) !SpawnedExec {
    var in_pipe: [2]i32 = undefined;
    var out_pipe: [2]i32 = undefined;
    var err_pipe: [2]i32 = undefined;
    if (linux.errno(linux.pipe2(&in_pipe, .{ .CLOEXEC = true })) != .SUCCESS) return error.PipeFailed;
    errdefer {
        _ = linux.close(in_pipe[0]);
        _ = linux.close(in_pipe[1]);
    }
    if (linux.errno(linux.pipe2(&out_pipe, .{ .CLOEXEC = true })) != .SUCCESS) return error.PipeFailed;
    errdefer {
        _ = linux.close(out_pipe[0]);
        _ = linux.close(out_pipe[1]);
    }
    if (linux.errno(linux.pipe2(&err_pipe, .{ .CLOEXEC = true })) != .SUCCESS) return error.PipeFailed;
    errdefer {
        _ = linux.close(err_pipe[0]);
        _ = linux.close(err_pipe[1]);
    }

    const pid = try compat.fork();
    if (pid == 0) {
        _ = linux.dup2(in_pipe[0], 0);
        _ = linux.dup2(out_pipe[1], 1);
        _ = linux.dup2(err_pipe[1], 2);
        _ = linux.close(in_pipe[0]);
        _ = linux.close(in_pipe[1]);
        _ = linux.close(out_pipe[0]);
        _ = linux.close(out_pipe[1]);
        _ = linux.close(err_pipe[0]);
        _ = linux.close(err_pipe[1]);

        if (cd.len > 0) {
            var cdbuf: [std.fs.max_path_bytes]u8 = undefined;
            if (cd.len < cdbuf.len) {
                @memcpy(cdbuf[0..cd.len], cd);
                cdbuf[cd.len] = 0;
                _ = linux.chdir(cdbuf[0..cd.len :0]);
            }
        }

        var cmd_buf: [16384]u8 = undefined;
        const c_len = @min(cmd.len, cmd_buf.len - 1);
        @memcpy(cmd_buf[0..c_len], cmd[0..c_len]);
        cmd_buf[c_len] = 0;

        const sh: [*:0]const u8 = "/bin/sh";
        const flag: [*:0]const u8 = "-c";
        const cmd_z: [*:0]const u8 = cmd_buf[0..c_len :0];
        const argv = [_:null]?[*:0]const u8{ sh, flag, cmd_z, null };
        _ = execv(sh, &argv);
        compat.exitNow(127);
    }

    _ = linux.close(in_pipe[0]);
    _ = linux.close(out_pipe[1]);
    _ = linux.close(err_pipe[1]);
    setNonBlock(out_pipe[0]);
    setNonBlock(err_pipe[0]);

    return .{
        .pid = pid,
        .stdin_fd = in_pipe[1],
        .stdout_fd = out_pipe[0],
        .stderr_fd = err_pipe[0],
    };
}

pub fn spawnPty(allocator: std.mem.Allocator, rows: u16, cols: u16, term: []const u8, cd: []const u8, cmd: []const u8) !SpawnedPty {
    var pty = try pty_mod.Pty.create(allocator);
    errdefer pty.deinit();
    pty.setWindowSize(if (rows > 0) rows else 24, if (cols > 0) cols else 80) catch {};

    const pid = try compat.fork();
    if (pid == 0) {
        _ = std.c.setsid();
        const slave_fd = compat.open(pty.slave_path, .{ .ACCMODE = .RDWR }, 0) catch compat.exitNow(126);
        _ = compat.ioctlRaw(slave_fd, 0x540E, 0);
        _ = linux.dup2(slave_fd, 0);
        _ = linux.dup2(slave_fd, 1);
        _ = linux.dup2(slave_fd, 2);
        if (slave_fd > 2) _ = linux.close(slave_fd);
        _ = linux.close(pty.master_fd);

        if (term.len > 0) {
            var tbuf: [128]u8 = undefined;
            const tl = @min(term.len, tbuf.len - 1);
            @memcpy(tbuf[0..tl], term[0..tl]);
            tbuf[tl] = 0;
            _ = setenv("TERM", tbuf[0..tl :0], 1);
        }
        if (cd.len > 0) {
            var cdbuf: [std.fs.max_path_bytes]u8 = undefined;
            if (cd.len < cdbuf.len) {
                @memcpy(cdbuf[0..cd.len], cd);
                cdbuf[cd.len] = 0;
                _ = linux.chdir(cdbuf[0..cd.len :0]);
            }
        }

        if (cmd.len > 0) {
            var cmd_buf: [16384]u8 = undefined;
            const cl = @min(cmd.len, cmd_buf.len - 1);
            @memcpy(cmd_buf[0..cl], cmd[0..cl]);
            cmd_buf[cl] = 0;
            const sh: [*:0]const u8 = "/bin/sh";
            const flag: [*:0]const u8 = "-c";
            const cmd_z: [*:0]const u8 = cmd_buf[0..cl :0];
            const argv = [_:null]?[*:0]const u8{ sh, flag, cmd_z, null };
            _ = execv(sh, &argv);
        } else {
            const shell_ptr = std.c.getenv("SHELL") orelse "/bin/sh";
            const argv = [_:null]?[*:0]const u8{ shell_ptr, "-l", null };
            _ = execv(shell_ptr, &argv);
            const fallback = [_:null]?[*:0]const u8{ "/bin/sh", null };
            _ = execv("/bin/sh", &fallback);
        }
        compat.exitNow(127);
    }

    setNonBlock(pty.master_fd);
    return .{ .pid = pid, .pty = pty };
}

extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;
extern "c" fn execv(path: [*:0]const u8, argv: [*:null]const ?[*:0]const u8) c_int;

fn setNonBlock(fd: posix.fd_t) void {
    const cur = linux.fcntl(fd, posix.F.GETFL, @as(usize, 0));
    if (linux.errno(cur) == .SUCCESS) {
        _ = linux.fcntl(fd, posix.F.SETFL, cur | 0o4000);
    }
}

fn appendU16Bytes(allocator: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    if (s.len > std.math.maxInt(u16)) return error.FieldTooLong;
    var b: [2]u8 = undefined;
    std.mem.writeInt(u16, &b, @intCast(s.len), .big);
    try out.appendSlice(allocator, &b);
    try out.appendSlice(allocator, s);
}

fn appendU32Bytes(allocator: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    var b: [4]u8 = undefined;
    std.mem.writeInt(u32, &b, @intCast(s.len), .big);
    try out.appendSlice(allocator, &b);
    try out.appendSlice(allocator, s);
}

fn readU16Bytes(buf: []const u8, pos: *usize) ![]const u8 {
    if (pos.* + 2 > buf.len) return error.InvalidPayload;
    const len: usize = std.mem.readInt(u16, buf[pos.*..][0..2], .big);
    pos.* += 2;
    if (pos.* + len > buf.len) return error.InvalidPayload;
    const out = buf[pos.* .. pos.* + len];
    pos.* += len;
    return out;
}

fn readU32Bytes(buf: []const u8, pos: *usize) ![]const u8 {
    if (pos.* + 4 > buf.len) return error.InvalidPayload;
    const len: usize = std.mem.readInt(u32, buf[pos.*..][0..4], .big);
    pos.* += 4;
    if (pos.* + len > buf.len) return error.InvalidPayload;
    const out = buf[pos.* .. pos.* + len];
    pos.* += len;
    return out;
}

test "attached exec and pty request codecs" {
    const allocator = std.testing.allocator;
    const enc = try encodeExecReq(allocator, "/tmp", "echo hello");
    defer allocator.free(enc);
    const dec = try decodeExecReq(enc);
    try std.testing.expectEqualStrings("/tmp", dec.cd);
    try std.testing.expectEqualStrings("echo hello", dec.cmd);

    const penc = try encodePtyReq(allocator, 40, 120, "xterm-256color", "/home", "");
    defer allocator.free(penc);
    const pdec = try decodePtyReq(penc);
    try std.testing.expectEqual(@as(u16, 40), pdec.rows);
    try std.testing.expectEqual(@as(u16, 120), pdec.cols);
    try std.testing.expectEqualStrings("xterm-256color", pdec.term);
}
