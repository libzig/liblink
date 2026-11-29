const std = @import("std");
const posix = std.posix;
const c = std.c;
const compat = @import("../compat.zig");

/// Terminal mode opcodes from RFC 4254 Section 8
pub const TTY_OP_END = 0;
pub const VINTR = 1;
pub const VQUIT = 2;
pub const VERASE = 3;
pub const VKILL = 4;
pub const VEOF = 5;
pub const VEOL = 6;
pub const VEOL2 = 7;
pub const VSTART = 8;
pub const VSTOP = 9;
pub const VSUSP = 10;
pub const VDSUSP = 11;
pub const VREPRINT = 12;
pub const VWERASE = 13;
pub const VLNEXT = 14;
pub const VFLUSH = 15;
pub const VSWTCH = 16;
pub const VSTATUS = 17;
pub const VDISCARD = 18;

// Input modes
pub const IGNPAR = 30;
pub const PARMRK = 31;
pub const INPCK = 32;
pub const ISTRIP = 33;
pub const INLCR = 34;
pub const IGNCR = 35;
pub const ICRNL = 36;
pub const IUCLC = 37;
pub const IXON = 38;
pub const IXANY = 39;
pub const IXOFF = 40;
pub const IMAXBEL = 41;

// Local modes
pub const ISIG = 50;
pub const ICANON = 51;
pub const XCASE = 52;
pub const ECHO = 53;
pub const ECHOE = 54;
pub const ECHOK = 55;
pub const ECHONL = 56;
pub const NOFLSH = 57;
pub const TOSTOP = 58;
pub const IEXTEN = 59;
pub const ECHOCTL = 60;
pub const ECHOKE = 61;
pub const PENDIN = 62;

// Output modes
pub const OPOST = 70;
pub const OLCUC = 71;
pub const ONLCR = 72;
pub const OCRNL = 73;
pub const ONOCR = 74;
pub const ONLRET = 75;

// Control modes
pub const CS7 = 90;
pub const CS8 = 91;
pub const PARENB = 92;
pub const PARODD = 93;

// Baud rates
pub const TTY_OP_ISPEED = 128;
pub const TTY_OP_OSPEED = 129;

pub fn encodeTerminalModes(allocator: std.mem.Allocator) ![]u8 {
    var termios_p: c.termios = undefined;
    if (c.tcgetattr(posix.STDIN_FILENO, &termios_p) != 0) {
        return try encodeMinimalModes(allocator);
    }

    var buffer: [512]u8 = undefined;
    var offset: usize = 0;

    const encodeByte = struct {
        fn call(buf: []u8, idx: *usize, opcode: u8, value: u32) !void {
            buf[idx.*] = opcode;
            idx.* += 1;
            buf[idx.*] = @intCast((value >> 24) & 0xFF);
            idx.* += 1;
            buf[idx.*] = @intCast((value >> 16) & 0xFF);
            idx.* += 1;
            buf[idx.*] = @intCast((value >> 8) & 0xFF);
            idx.* += 1;
            buf[idx.*] = @intCast(value & 0xFF);
            idx.* += 1;
        }
    }.call;

    if (termios_p.cc[@intFromEnum(c.V.INTR)] != 0) try encodeByte(&buffer, &offset, VINTR, termios_p.cc[@intFromEnum(c.V.INTR)]);
    if (termios_p.cc[@intFromEnum(c.V.QUIT)] != 0) try encodeByte(&buffer, &offset, VQUIT, termios_p.cc[@intFromEnum(c.V.QUIT)]);
    if (termios_p.cc[@intFromEnum(c.V.ERASE)] != 0) try encodeByte(&buffer, &offset, VERASE, termios_p.cc[@intFromEnum(c.V.ERASE)]);
    if (termios_p.cc[@intFromEnum(c.V.KILL)] != 0) try encodeByte(&buffer, &offset, VKILL, termios_p.cc[@intFromEnum(c.V.KILL)]);
    if (termios_p.cc[@intFromEnum(c.V.EOF)] != 0) try encodeByte(&buffer, &offset, VEOF, termios_p.cc[@intFromEnum(c.V.EOF)]);
    if (termios_p.cc[@intFromEnum(c.V.EOL)] != 0) try encodeByte(&buffer, &offset, VEOL, termios_p.cc[@intFromEnum(c.V.EOL)]);
    if (termios_p.cc[@intFromEnum(c.V.SUSP)] != 0) try encodeByte(&buffer, &offset, VSUSP, termios_p.cc[@intFromEnum(c.V.SUSP)]);

    try encodeByte(&buffer, &offset, IGNPAR, @intFromBool(termios_p.iflag.IGNPAR));
    try encodeByte(&buffer, &offset, PARMRK, @intFromBool(termios_p.iflag.PARMRK));
    try encodeByte(&buffer, &offset, INPCK, @intFromBool(termios_p.iflag.INPCK));
    try encodeByte(&buffer, &offset, ISTRIP, @intFromBool(termios_p.iflag.ISTRIP));
    try encodeByte(&buffer, &offset, INLCR, @intFromBool(termios_p.iflag.INLCR));
    try encodeByte(&buffer, &offset, IGNCR, @intFromBool(termios_p.iflag.IGNCR));
    try encodeByte(&buffer, &offset, ICRNL, @intFromBool(termios_p.iflag.ICRNL));
    try encodeByte(&buffer, &offset, IXON, @intFromBool(termios_p.iflag.IXON));
    try encodeByte(&buffer, &offset, IXANY, @intFromBool(termios_p.iflag.IXANY));
    try encodeByte(&buffer, &offset, IXOFF, @intFromBool(termios_p.iflag.IXOFF));

    try encodeByte(&buffer, &offset, ISIG, @intFromBool(termios_p.lflag.ISIG));
    try encodeByte(&buffer, &offset, ICANON, @intFromBool(termios_p.lflag.ICANON));
    try encodeByte(&buffer, &offset, ECHO, @intFromBool(termios_p.lflag.ECHO));
    try encodeByte(&buffer, &offset, ECHOE, @intFromBool(termios_p.lflag.ECHOE));
    try encodeByte(&buffer, &offset, ECHOK, @intFromBool(termios_p.lflag.ECHOK));
    try encodeByte(&buffer, &offset, ECHONL, @intFromBool(termios_p.lflag.ECHONL));
    try encodeByte(&buffer, &offset, NOFLSH, @intFromBool(termios_p.lflag.NOFLSH));
    try encodeByte(&buffer, &offset, TOSTOP, @intFromBool(termios_p.lflag.TOSTOP));
    try encodeByte(&buffer, &offset, IEXTEN, @intFromBool(termios_p.lflag.IEXTEN));

    try encodeByte(&buffer, &offset, OPOST, @intFromBool(termios_p.oflag.OPOST));
    try encodeByte(&buffer, &offset, ONLCR, @intFromBool(termios_p.oflag.ONLCR));

    const ispeed = compat.cfgetispeed(&termios_p);
    const ospeed = compat.cfgetospeed(&termios_p);
    try encodeByte(&buffer, &offset, TTY_OP_ISPEED, speedToBaud(ispeed));
    try encodeByte(&buffer, &offset, TTY_OP_OSPEED, speedToBaud(ospeed));

    buffer[offset] = TTY_OP_END;
    offset += 1;

    return try allocator.dupe(u8, buffer[0..offset]);
}

fn encodeMinimalModes(allocator: std.mem.Allocator) ![]u8 {
    var buffer: [256]u8 = undefined;
    var offset: usize = 0;

    const encodeByte = struct {
        fn call(buf: []u8, idx: *usize, opcode: u8, value: u32) !void {
            buf[idx.*] = opcode;
            idx.* += 1;
            buf[idx.*] = @intCast((value >> 24) & 0xFF);
            idx.* += 1;
            buf[idx.*] = @intCast((value >> 16) & 0xFF);
            idx.* += 1;
            buf[idx.*] = @intCast((value >> 8) & 0xFF);
            idx.* += 1;
            buf[idx.*] = @intCast(value & 0xFF);
            idx.* += 1;
        }
    }.call;

    try encodeByte(&buffer, &offset, VINTR, 3);
    try encodeByte(&buffer, &offset, VQUIT, 28);
    try encodeByte(&buffer, &offset, VERASE, 127);
    try encodeByte(&buffer, &offset, VEOF, 4);
    try encodeByte(&buffer, &offset, ISIG, 1);
    try encodeByte(&buffer, &offset, ICANON, 1);
    try encodeByte(&buffer, &offset, ECHO, 1);
    try encodeByte(&buffer, &offset, ECHOE, 1);
    try encodeByte(&buffer, &offset, ECHOK, 1);
    try encodeByte(&buffer, &offset, OPOST, 1);
    try encodeByte(&buffer, &offset, ONLCR, 1);

    buffer[offset] = TTY_OP_END;
    offset += 1;

    return try allocator.dupe(u8, buffer[0..offset]);
}

fn decodeModeValue(encoded: []const u8, start: usize) u32 {
    return (@as(u32, encoded[start + 1]) << 24) |
        (@as(u32, encoded[start + 2]) << 16) |
        (@as(u32, encoded[start + 3]) << 8) |
        @as(u32, encoded[start + 4]);
}

pub fn applyTerminalModes(fd: posix.fd_t, encoded: []const u8) !void {
    if (encoded.len == 0) return;

    var termios_p: c.termios = undefined;
    if (c.tcgetattr(fd, &termios_p) != 0) {
        return error.TcGetAttrFailed;
    }

    try applyEncodedTerminalModesToTermios(&termios_p, encoded);

    if (c.tcsetattr(fd, .NOW, &termios_p) != 0) {
        return error.TcSetAttrFailed;
    }
}

pub fn applyEncodedTerminalModesToTermios(termios_p: *c.termios, encoded: []const u8) !void {
    var offset: usize = 0;

    while (offset < encoded.len) {
        const opcode = encoded[offset];
        if (opcode == TTY_OP_END) return;
        if (offset + 5 > encoded.len) return error.InvalidTerminalModes;

        const value = decodeModeValue(encoded, offset);
        applyMode(termios_p, opcode, value);
        offset += 5;
    }

    return error.InvalidTerminalModes;
}

pub fn speedToBaud(speed: c.speed_t) u32 {
    return switch (speed) {
        .B0 => 0,
        .B50 => 50,
        .B75 => 75,
        .B110 => 110,
        .B134 => 134,
        .B150 => 150,
        .B200 => 200,
        .B300 => 300,
        .B600 => 600,
        .B1200 => 1200,
        .B1800 => 1800,
        .B2400 => 2400,
        .B4800 => 4800,
        .B9600 => 9600,
        .B19200 => 19200,
        .B38400 => 38400,
        .B57600 => 57600,
        .B115200 => 115200,
        .B230400 => 230400,
        .B460800 => 460800,
        .B500000 => 500000,
        .B576000 => 576000,
        .B921600 => 921600,
        .B1000000 => 1000000,
        .B1152000 => 1152000,
        .B1500000 => 1500000,
        .B2000000 => 2000000,
        .B2500000 => 2500000,
        .B3000000 => 3000000,
        .B3500000 => 3500000,
        .B4000000 => 4000000,
    };
}

pub fn baudToSpeed(baud: u32) ?c.speed_t {
    return switch (baud) {
        0 => .B0,
        50 => .B50,
        75 => .B75,
        110 => .B110,
        134 => .B134,
        150 => .B150,
        200 => .B200,
        300 => .B300,
        600 => .B600,
        1200 => .B1200,
        1800 => .B1800,
        2400 => .B2400,
        4800 => .B4800,
        9600 => .B9600,
        19200 => .B19200,
        38400 => .B38400,
        57600 => .B57600,
        115200 => .B115200,
        230400 => .B230400,
        460800 => .B460800,
        500000 => .B500000,
        576000 => .B576000,
        921600 => .B921600,
        1000000 => .B1000000,
        1152000 => .B1152000,
        1500000 => .B1500000,
        2000000 => .B2000000,
        2500000 => .B2500000,
        3000000 => .B3000000,
        3500000 => .B3500000,
        4000000 => .B4000000,
        else => null,
    };
}

fn setCc(termios_p: *c.termios, which: c.V, value: u32) void {
    const idx: usize = @intFromEnum(which);
    if (idx < termios_p.cc.len) {
        termios_p.cc[idx] = @intCast(@min(value, 255));
    }
}

fn applyMode(termios_p: *c.termios, opcode: u8, value: u32) void {
    const on = value != 0;
    switch (opcode) {
        VINTR => setCc(termios_p, .INTR, value),
        VQUIT => setCc(termios_p, .QUIT, value),
        VERASE => setCc(termios_p, .ERASE, value),
        VKILL => setCc(termios_p, .KILL, value),
        VEOF => setCc(termios_p, .EOF, value),
        VEOL => setCc(termios_p, .EOL, value),
        VEOL2 => setCc(termios_p, .EOL2, value),
        VSTART => setCc(termios_p, .START, value),
        VSTOP => setCc(termios_p, .STOP, value),
        VSUSP => setCc(termios_p, .SUSP, value),
        VREPRINT => setCc(termios_p, .REPRINT, value),
        VWERASE => setCc(termios_p, .WERASE, value),
        VLNEXT => setCc(termios_p, .LNEXT, value),
        VFLUSH, VDISCARD => setCc(termios_p, .DISCARD, value),
        VSWTCH => setCc(termios_p, .SWTC, value),

        IGNPAR => termios_p.iflag.IGNPAR = on,
        PARMRK => termios_p.iflag.PARMRK = on,
        INPCK => termios_p.iflag.INPCK = on,
        ISTRIP => termios_p.iflag.ISTRIP = on,
        INLCR => termios_p.iflag.INLCR = on,
        IGNCR => termios_p.iflag.IGNCR = on,
        ICRNL => termios_p.iflag.ICRNL = on,
        IUCLC => termios_p.iflag.IUCLC = on,
        IXON => termios_p.iflag.IXON = on,
        IXANY => termios_p.iflag.IXANY = on,
        IXOFF => termios_p.iflag.IXOFF = on,
        IMAXBEL => termios_p.iflag.IMAXBEL = on,

        ISIG => termios_p.lflag.ISIG = on,
        ICANON => termios_p.lflag.ICANON = on,
        XCASE => termios_p.lflag.XCASE = on,
        ECHO => termios_p.lflag.ECHO = on,
        ECHOE => termios_p.lflag.ECHOE = on,
        ECHOK => termios_p.lflag.ECHOK = on,
        ECHONL => termios_p.lflag.ECHONL = on,
        NOFLSH => termios_p.lflag.NOFLSH = on,
        TOSTOP => termios_p.lflag.TOSTOP = on,
        IEXTEN => termios_p.lflag.IEXTEN = on,
        ECHOCTL => termios_p.lflag.ECHOCTL = on,
        ECHOKE => termios_p.lflag.ECHOKE = on,
        PENDIN => termios_p.lflag.PENDIN = on,

        OPOST => termios_p.oflag.OPOST = on,
        OLCUC => termios_p.oflag.OLCUC = on,
        ONLCR => termios_p.oflag.ONLCR = on,
        OCRNL => termios_p.oflag.OCRNL = on,
        ONOCR => termios_p.oflag.ONOCR = on,
        ONLRET => termios_p.oflag.ONLRET = on,

        CS7 => termios_p.cflag.CSIZE = .CS7,
        CS8 => termios_p.cflag.CSIZE = .CS8,
        PARENB => termios_p.cflag.PARENB = on,
        PARODD => termios_p.cflag.PARODD = on,

        TTY_OP_ISPEED => if (baudToSpeed(value)) |speed| {
            _ = compat.cfsetispeed(termios_p, speed);
        },
        TTY_OP_OSPEED => if (baudToSpeed(value)) |speed| {
            _ = compat.cfsetospeed(termios_p, speed);
        },

        else => {},
    }
}

fn appendEncodedMode(allocator: std.mem.Allocator, list: *std.ArrayList(u8), opcode: u8, value: u32) !void {
    try list.append(allocator, opcode);

    var bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &bytes, value, .big);
    try list.appendSlice(allocator, &bytes);
}

test "encodeMinimalModes includes expected defaults" {
    const allocator = std.testing.allocator;

    const encoded = try encodeMinimalModes(allocator);
    defer allocator.free(encoded);

    try std.testing.expect(encoded.len > 1);
    try std.testing.expectEqual(TTY_OP_END, encoded[encoded.len - 1]);

    var offset: usize = 0;
    var found_intr = false;
    var found_eof = false;
    var found_icanon = false;
    var found_echo = false;

    while (offset < encoded.len and encoded[offset] != TTY_OP_END) : (offset += 5) {
        try std.testing.expect(offset + 5 <= encoded.len);

        const opcode = encoded[offset];
        const value = decodeModeValue(encoded, offset);

        switch (opcode) {
            VINTR => {
                found_intr = true;
                try std.testing.expectEqual(@as(u32, 3), value);
            },
            VEOF => {
                found_eof = true;
                try std.testing.expectEqual(@as(u32, 4), value);
            },
            ICANON => {
                found_icanon = true;
                try std.testing.expectEqual(@as(u32, 1), value);
            },
            ECHO => {
                found_echo = true;
                try std.testing.expectEqual(@as(u32, 1), value);
            },
            else => {},
        }
    }

    try std.testing.expect(found_intr);
    try std.testing.expect(found_eof);
    try std.testing.expect(found_icanon);
    try std.testing.expect(found_echo);
}

test "encodeMinimalModes entries are fixed-width and end terminated" {
    const allocator = std.testing.allocator;

    const encoded = try encodeMinimalModes(allocator);
    defer allocator.free(encoded);

    const payload_len = encoded.len - 1;
    try std.testing.expectEqual(@as(usize, 0), payload_len % 5);
    try std.testing.expectEqual(TTY_OP_END, encoded[encoded.len - 1]);
}

test "encodeTerminalModes always terminates with TTY_OP_END" {
    const allocator = std.testing.allocator;

    const encoded = try encodeTerminalModes(allocator);
    defer allocator.free(encoded);

    try std.testing.expect(encoded.len > 0);
    try std.testing.expectEqual(TTY_OP_END, encoded[encoded.len - 1]);
}

test "speed conversion uses baud values instead of raw termios constants" {
    try std.testing.expectEqual(@as(u32, 38400), speedToBaud(.B38400));
    try std.testing.expectEqual(c.speed_t.B38400, baudToSpeed(38400).?);
    try std.testing.expectEqual(@as(?c.speed_t, null), baudToSpeed(12345));
}

test "applyEncodedTerminalModesToTermios updates flags control chars and speed" {
    const allocator = std.testing.allocator;

    var encoded: std.ArrayList(u8) = .empty;
    defer encoded.deinit(allocator);

    try appendEncodedMode(allocator, &encoded, ECHO, 0);
    try appendEncodedMode(allocator, &encoded, ICANON, 0);
    try appendEncodedMode(allocator, &encoded, IXON, 1);
    try appendEncodedMode(allocator, &encoded, VERASE, 127);
    try appendEncodedMode(allocator, &encoded, OPOST, 1);
    try appendEncodedMode(allocator, &encoded, TTY_OP_ISPEED, 38400);
    try appendEncodedMode(allocator, &encoded, TTY_OP_OSPEED, 38400);
    try encoded.append(allocator, TTY_OP_END);

    var termios_p = std.mem.zeroes(c.termios);
    try applyEncodedTerminalModesToTermios(&termios_p, encoded.items);

    try std.testing.expect(!termios_p.lflag.ECHO);
    try std.testing.expect(!termios_p.lflag.ICANON);
    try std.testing.expect(termios_p.iflag.IXON);
    try std.testing.expect(termios_p.oflag.OPOST);
    try std.testing.expectEqual(@as(u8, 127), termios_p.cc[@intFromEnum(c.V.ERASE)]);
    try std.testing.expectEqual(@as(u32, 38400), speedToBaud(compat.cfgetispeed(&termios_p)));
    try std.testing.expectEqual(@as(u32, 38400), speedToBaud(compat.cfgetospeed(&termios_p)));
}

test "applyEncodedTerminalModesToTermios rejects truncated payloads" {
    const truncated = [_]u8{ ECHO, 0, 0, 0 };
    var termios_p = std.mem.zeroes(c.termios);

    try std.testing.expectError(error.InvalidTerminalModes, applyEncodedTerminalModesToTermios(&termios_p, &truncated));
}
