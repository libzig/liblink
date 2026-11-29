const std = @import("std");
const posix = std.posix;
const linux = std.os.linux;
const c = std.c;

pub const Statvfs = extern struct {
    f_bsize: c_ulong,
    f_frsize: c_ulong,
    f_blocks: u64,
    f_bfree: u64,
    f_bavail: u64,
    f_files: u64,
    f_ffree: u64,
    f_favail: u64,
    f_fsid: c_ulong,
    f_flag: c_ulong,
    f_namemax: c_ulong,
    f_type: c_uint,
    __f_spare: [5]c_int,
};

pub const Utimbuf = extern struct {
    actime: c_long,
    modtime: c_long,
};

const c_ext = struct {
    extern "c" fn close(fd: c_int) c_int;
    extern "c" fn fork() posix.pid_t;
    extern "c" fn _exit(status: c_int) noreturn;
    extern "c" fn socket(domain: c_int, sock_type: c_int, protocol: c_int) c_int;
    extern "c" fn ioctl(fd: c_int, request: c_ulong, ...) c_int;
    extern "c" fn initgroups(user: [*:0]const u8, group: posix.gid_t) c_int;
    extern "c" fn setregid(rgid: posix.gid_t, egid: posix.gid_t) c_int;
    extern "c" fn setreuid(ruid: posix.uid_t, euid: posix.uid_t) c_int;
    extern "c" fn statvfs(path: [*:0]const u8, buf: *Statvfs) c_int;
    extern "c" fn chown(path: [*:0]const u8, owner: posix.uid_t, group: posix.gid_t) c_int;
    extern "c" fn utime(path: [*:0]const u8, times: ?*const Utimbuf) c_int;
    extern "c" fn cfgetispeed(termios_p: *const c.termios) c.speed_t;
    extern "c" fn cfgetospeed(termios_p: *const c.termios) c.speed_t;
    extern "c" fn cfsetispeed(termios_p: *c.termios, speed: c.speed_t) c_int;
    extern "c" fn cfsetospeed(termios_p: *c.termios, speed: c.speed_t) c_int;
    extern "c" fn kill(pid: posix.pid_t, sig: c_int) c_int;
};

pub fn io() std.Io {
    return std.Io.Threaded.global_single_threaded.io();
}

// Time & sleep
pub fn milliTimestamp() i64 {
    return std.Io.Clock.real.now(io()).toMilliseconds();
}

pub fn nanoTimestamp() i128 {
    return @as(i128, std.Io.Clock.real.now(io()).toNanoseconds());
}

pub fn sleepNs(ns: u64) void {
    io().sleep(.fromNanoseconds(@intCast(ns)), .awake) catch {};
}

// Random
pub fn randomBytes(buf: []u8) void {
    io().random(buf);
}

// Env & process
pub fn getEnvVarOwned(allocator: std.mem.Allocator, name: []const u8) ![]u8 {
    if (name.len == 0 or name.len >= 512) return error.EnvironmentVariableNotFound;
    var buf: [512]u8 = undefined;
    @memcpy(buf[0..name.len], name);
    buf[name.len] = 0;
    const raw = c.getenv(buf[0..name.len :0]) orelse return error.EnvironmentVariableNotFound;
    return allocator.dupe(u8, std.mem.span(raw));
}

pub fn selfExePathAlloc(allocator: std.mem.Allocator) ![:0]u8 {
    return std.process.executablePathAlloc(io(), allocator);
}

pub fn getuid() posix.uid_t {
    return c.getuid();
}

pub fn getpid() posix.pid_t {
    return c.getpid();
}

pub fn fork() !posix.pid_t {
    const rc = c_ext.fork();
    if (rc < 0) return error.SystemResources;
    return rc;
}

pub fn exitNow(status: u8) noreturn {
    c_ext._exit(@intCast(status));
}

pub fn execveZ(
    path: [*:0]const u8,
    argv: [*:null]const ?[*:0]const u8,
    envp: [*:null]const ?[*:0]const u8,
) error{ExecFailed} {
    _ = c.execve(path, argv, envp);
    return error.ExecFailed;
}

pub const WaitPidResult = struct {
    pid: posix.pid_t,
    status: u32,
};

pub fn waitpid(pid: posix.pid_t, flags: u32) WaitPidResult {
    var status: c_int = 0;
    while (true) {
        const rc = c.waitpid(pid, &status, @intCast(flags));
        if (rc < 0 and posix.errno(rc) == .INTR) continue;
        return .{
            .pid = if (rc < 0) 0 else rc,
            .status = @bitCast(status),
        };
    }
}

pub fn killRaw(pid: posix.pid_t, sig: c_int) !void {
    const rc = c_ext.kill(pid, sig);
    if (rc == 0) return;
    return switch (posix.errno(rc)) {
        .PERM => error.PermissionDenied,
        .SRCH => error.ProcessNotFound,
        else => error.Unexpected,
    };
}

pub fn initgroups(user: [*:0]const u8, gid: posix.gid_t) c_int {
    return c_ext.initgroups(user, gid);
}

pub fn setregid(rgid: posix.gid_t, egid: posix.gid_t) !void {
    if (c_ext.setregid(rgid, egid) != 0) return error.PermissionDenied;
}

pub fn setreuid(ruid: posix.uid_t, euid: posix.uid_t) !void {
    if (c_ext.setreuid(ruid, euid) != 0) return error.PermissionDenied;
}

pub fn statvfs(path: [*:0]const u8, buf: *Statvfs) c_int {
    return c_ext.statvfs(path, buf);
}

pub fn chown(path: [*:0]const u8, owner: posix.uid_t, group: posix.gid_t) c_int {
    return c_ext.chown(path, owner, group);
}

pub fn utime(path: [*:0]const u8, times: ?*const Utimbuf) c_int {
    return c_ext.utime(path, times);
}

pub fn cfgetispeed(termios_p: *const c.termios) c.speed_t {
    return c_ext.cfgetispeed(termios_p);
}

pub fn cfgetospeed(termios_p: *const c.termios) c.speed_t {
    return c_ext.cfgetospeed(termios_p);
}

pub fn cfsetispeed(termios_p: *c.termios, speed: c.speed_t) c_int {
    return c_ext.cfsetispeed(termios_p, speed);
}

pub fn cfsetospeed(termios_p: *c.termios, speed: c.speed_t) c_int {
    return c_ext.cfsetospeed(termios_p, speed);
}

pub fn ioctlRaw(fd: posix.fd_t, req: c_ulong, arg: usize) c_int {
    return c_ext.ioctl(fd, req, arg);
}

pub fn statPath(path: [*:0]const u8) !linux.Statx {
    var st: linux.Statx = undefined;
    const rc = linux.statx(linux.AT.FDCWD, path, 0, linux.STATX.BASIC_STATS, &st);
    if (linux.errno(rc) != .SUCCESS) return error.FileNotFound;
    return st;
}

pub fn lstatPath(path: [*:0]const u8) !linux.Statx {
    var st: linux.Statx = undefined;
    const rc = linux.statx(linux.AT.FDCWD, path, linux.AT.SYMLINK_NOFOLLOW, linux.STATX.BASIC_STATS, &st);
    if (linux.errno(rc) != .SUCCESS) return error.FileNotFound;
    return st;
}

pub fn fstatFd(fd: posix.fd_t) !linux.Statx {
    var st: linux.Statx = undefined;
    const rc = linux.statx(fd, "", linux.AT.EMPTY_PATH, linux.STATX.BASIC_STATS, &st);
    if (linux.errno(rc) != .SUCCESS) return error.Unexpected;
    return st;
}

// POSIX FD wrappers
pub fn closeFd(fd: posix.fd_t) void {
    _ = c_ext.close(fd);
}

pub fn open(path: []const u8, flags: posix.O, mode: posix.mode_t) !posix.fd_t {
    const z = try posix.toPosixPath(path);
    return openZ(&z, flags, mode);
}

pub fn openZ(path: [*:0]const u8, flags: posix.O, mode: posix.mode_t) !posix.fd_t {
    while (true) {
        const rc = c.open(path, flags, mode);
        if (rc >= 0) return rc;
        switch (posix.errno(rc)) {
            .INTR => continue,
            .ACCES, .PERM => return error.AccessDenied,
            .EXIST => return error.PathAlreadyExists,
            .NOENT => return error.FileNotFound,
            .NOTDIR => return error.NotDir,
            .ISDIR => return error.IsDir,
            else => |e| return posix.unexpectedErrno(e),
        }
    }
}

pub fn readFd(fd: posix.fd_t, buf: []u8) posix.ReadError!usize {
    return posix.read(fd, buf);
}

pub fn writeFd(fd: posix.fd_t, bytes: []const u8) !usize {
    if (bytes.len == 0) return 0;
    while (true) {
        const rc = c.write(fd, bytes.ptr, bytes.len);
        if (rc >= 0) return @intCast(rc);
        switch (posix.errno(rc)) {
            .INTR => continue,
            .AGAIN => return error.WouldBlock,
            .BADF => return error.NotOpenForWriting,
            .PIPE => return error.BrokenPipe,
            .CONNRESET => return error.ConnectionResetByPeer,
            .IO => return error.InputOutput,
            .NOSPC => return error.NoSpaceLeft,
            .PERM, .ACCES => return error.AccessDenied,
            else => |e| return posix.unexpectedErrno(e),
        }
    }
}

pub fn dup2(old_fd: posix.fd_t, new_fd: posix.fd_t) !void {
    while (true) {
        const rc = c.dup2(old_fd, new_fd);
        if (rc >= 0) return;
        switch (posix.errno(rc)) {
            .INTR => continue,
            else => |e| return posix.unexpectedErrno(e),
        }
    }
}

pub fn fcntl(fd: posix.fd_t, cmd: c_int, arg: usize) !usize {
    const rc = c.fcntl(fd, cmd, arg);
    if (rc < 0) return error.Unexpected;
    return @intCast(rc);
}

pub fn getcwd(buf: []u8) ![]u8 {
    const ptr = c.getcwd(buf.ptr, buf.len) orelse return error.NameTooLong;
    return std.mem.span(@as([*:0]u8, @ptrCast(ptr)));
}

// Network Address & Sockets
pub const Address = extern union {
    any: posix.sockaddr,
    in: posix.sockaddr.in,
    in6: posix.sockaddr.in6,

    pub fn parseIp(name: []const u8, port: u16) !Address {
        const ip = try std.Io.net.IpAddress.parse(name, port);
        return fromIpAddress(ip);
    }

    pub fn parseIp4(name: []const u8, port: u16) !Address {
        const ip = try std.Io.net.IpAddress.parseIp4(name, port);
        return fromIpAddress(ip);
    }

    pub fn parseIp6(name: []const u8, port: u16) !Address {
        const ip = try std.Io.net.IpAddress.parseIp6(name, port);
        return fromIpAddress(ip);
    }

    pub fn fromIpAddress(ip: std.Io.net.IpAddress) Address {
        var addr: Address = std.mem.zeroes(Address);
        switch (ip) {
            .ip4 => |v4| {
                addr.in = .{
                    .family = posix.AF.INET,
                    .port = std.mem.nativeToBig(u16, v4.port),
                    .addr = @bitCast(v4.bytes),
                };
            },
            .ip6 => |v6| {
                addr.in6 = .{
                    .family = posix.AF.INET6,
                    .port = std.mem.nativeToBig(u16, v6.port),
                    .flowinfo = v6.flow,
                    .addr = v6.bytes,
                    .scope_id = v6.interface.index,
                };
            },
        }
        return addr;
    }

    pub fn initPosix(sa: *align(4) const posix.sockaddr) Address {
        var addr: Address = std.mem.zeroes(Address);
        switch (sa.family) {
            posix.AF.INET => {
                const src: *const posix.sockaddr.in = @ptrCast(sa);
                addr.in = src.*;
            },
            posix.AF.INET6 => {
                const src: *const posix.sockaddr.in6 = @ptrCast(sa);
                addr.in6 = src.*;
            },
            else => {
                addr.any = sa.*;
            },
        }
        return addr;
    }

    pub fn getOsSockLen(self: Address) posix.socklen_t {
        return switch (self.any.family) {
            posix.AF.INET => @sizeOf(posix.sockaddr.in),
            posix.AF.INET6 => @sizeOf(posix.sockaddr.in6),
            else => @sizeOf(posix.sockaddr),
        };
    }

    pub fn getPort(self: Address) u16 {
        return switch (self.any.family) {
            posix.AF.INET => std.mem.bigToNative(u16, self.in.port),
            posix.AF.INET6 => std.mem.bigToNative(u16, self.in6.port),
            else => 0,
        };
    }

    pub fn eql(a: Address, b: Address) bool {
        if (a.any.family != b.any.family) return false;
        return switch (a.any.family) {
            posix.AF.INET => a.in.port == b.in.port and a.in.addr == b.in.addr,
            posix.AF.INET6 => a.in6.port == b.in6.port and
                std.mem.eql(u8, &a.in6.addr, &b.in6.addr) and
                a.in6.scope_id == b.in6.scope_id,
            else => false,
        };
    }
};

pub fn resolveAddress(allocator: std.mem.Allocator, name: []const u8, port: u16) !Address {
    if (Address.parseIp(name, port)) |addr| return addr else |_| {}

    const name_z = try allocator.dupeSentinel(u8, name, 0);
    defer allocator.free(name_z);

    var port_buf: [16]u8 = @splat(0);
    const port_str = try std.fmt.bufPrint(port_buf[0 .. port_buf.len - 1], "{d}", .{port});
    port_buf[port_str.len] = 0;
    const port_z: [*:0]const u8 = @ptrCast(&port_buf);

    var hints: c.addrinfo = std.mem.zeroes(c.addrinfo);
    hints.family = posix.AF.UNSPEC;
    hints.socktype = posix.SOCK.DGRAM;

    var res: ?*c.addrinfo = null;
    const rc = c.getaddrinfo(name_z.ptr, port_z, &hints, &res);
    if (@intFromEnum(rc) != 0) return error.UnknownHostName;
    const head = res orelse return error.UnknownHostName;
    defer c.freeaddrinfo(head);

    var cur: ?*c.addrinfo = head;
    while (cur) |info| : (cur = info.next) {
        if (info.addr) |sa| {
            if (sa.family == posix.AF.INET or sa.family == posix.AF.INET6) {
                return Address.initPosix(@alignCast(sa));
            }
        }
    }
    return error.UnknownHostName;
}

pub fn socket(domain: u32, sock_type: u32, protocol: u32) !posix.socket_t {
    const rc = c_ext.socket(@intCast(domain), @intCast(sock_type), @intCast(protocol));
    if (rc < 0) return error.SystemResources;
    return rc;
}

pub fn bind(fd: posix.socket_t, addr: *const posix.sockaddr, len: posix.socklen_t) !void {
    const rc = c.bind(fd, addr, len);
    if (rc != 0) {
        return switch (posix.errno(rc)) {
            .ADDRINUSE => error.AddressInUse,
            .ACCES, .PERM => error.AccessDenied,
            else => error.Unexpected,
        };
    }
}

pub fn connect(fd: posix.socket_t, addr: *const posix.sockaddr, len: posix.socklen_t) !void {
    while (true) {
        const rc = c.connect(fd, addr, len);
        if (rc == 0) return;
        switch (posix.errno(rc)) {
            .INTR => continue,
            .INPROGRESS, .AGAIN => return error.WouldBlock,
            .CONNREFUSED => return error.ConnectionRefused,
            .ACCES, .PERM => return error.AccessDenied,
            .TIMEDOUT => return error.ConnectionTimedOut,
            else => |e| return posix.unexpectedErrno(e),
        }
    }
}

pub fn setsockopt(fd: posix.socket_t, level: i32, optname: u32, opt: []const u8) !void {
    if (c.setsockopt(fd, level, optname, opt.ptr, @intCast(opt.len)) != 0) {
        return error.Unexpected;
    }
}

pub fn sendto(
    fd: posix.socket_t,
    buf: []const u8,
    flags: u32,
    dest_addr: ?*const posix.sockaddr,
    addrlen: posix.socklen_t,
) !usize {
    while (true) {
        const rc = c.sendto(fd, buf.ptr, buf.len, @intCast(flags), dest_addr, addrlen);
        if (rc >= 0) return @intCast(rc);
        switch (posix.errno(rc)) {
            .INTR => continue,
            .AGAIN => return error.WouldBlock,
            .CONNREFUSED => return error.ConnectionRefused,
            .CONNRESET => return error.ConnectionResetByPeer,
            .NETUNREACH, .HOSTUNREACH => return error.NetworkUnreachable,
            .PIPE => return error.BrokenPipe,
            else => |e| return posix.unexpectedErrno(e),
        }
    }
}

pub fn recv(fd: posix.socket_t, buf: []u8, flags: u32) !usize {
    while (true) {
        const rc = c.recv(fd, buf.ptr, buf.len, @intCast(flags));
        if (rc >= 0) return @intCast(rc);
        switch (posix.errno(rc)) {
            .INTR => continue,
            .AGAIN => return error.WouldBlock,
            .CONNREFUSED => return error.ConnectionRefused,
            .CONNRESET => return error.ConnectionResetByPeer,
            .NETUNREACH, .HOSTUNREACH => return error.NetworkUnreachable,
            else => |e| return posix.unexpectedErrno(e),
        }
    }
}

pub fn recvfrom(
    fd: posix.socket_t,
    buf: []u8,
    flags: u32,
    src_addr: ?*posix.sockaddr,
    addrlen: ?*posix.socklen_t,
) !usize {
    while (true) {
        const rc = c.recvfrom(fd, buf.ptr, buf.len, @intCast(flags), src_addr, addrlen);
        if (rc >= 0) return @intCast(rc);
        switch (posix.errno(rc)) {
            .INTR => continue,
            .AGAIN => return error.WouldBlock,
            .CONNREFUSED => return error.ConnectionRefused,
            .CONNRESET => return error.ConnectionResetByPeer,
            .NETUNREACH, .HOSTUNREACH => return error.NetworkUnreachable,
            else => |e| return posix.unexpectedErrno(e),
        }
    }
}

// Filesystem helpers
pub fn openFile(path: []const u8, opts: std.Io.Dir.OpenFileOptions) !std.Io.File {
    if (std.fs.path.isAbsolute(path)) {
        return std.Io.Dir.openFileAbsolute(io(), path, opts);
    }
    return std.Io.Dir.cwd().openFile(io(), path, opts);
}

pub fn createFile(path: []const u8, opts: std.Io.Dir.CreateFileOptions) !std.Io.File {
    if (std.fs.path.isAbsolute(path)) {
        return std.Io.Dir.createFileAbsolute(io(), path, opts);
    }
    return std.Io.Dir.cwd().createFile(io(), path, opts);
}

pub fn deleteFile(path: []const u8) !void {
    if (std.fs.path.isAbsolute(path)) {
        return std.Io.Dir.deleteFileAbsolute(io(), path);
    }
    return std.Io.Dir.cwd().deleteFile(io(), path);
}

pub fn makeDir(path: []const u8) !void {
    return std.Io.Dir.cwd().createDir(io(), path, .default_dir);
}

pub fn deleteDir(path: []const u8) !void {
    return std.Io.Dir.cwd().deleteDir(io(), path);
}

pub fn makePath(path: []const u8) !void {
    return std.Io.Dir.cwd().createDirPath(io(), path);
}

pub fn deleteTree(path: []const u8) !void {
    return std.Io.Dir.cwd().deleteTree(io(), path);
}

pub fn rename(old_path: []const u8, new_path: []const u8) !void {
    if (std.fs.path.isAbsolute(old_path) and std.fs.path.isAbsolute(new_path)) {
        return std.Io.Dir.renameAbsolute(old_path, new_path, io());
    }
    return std.Io.Dir.cwd().rename(old_path, std.Io.Dir.cwd(), new_path, io());
}

pub fn openDir(path: []const u8, opts: std.Io.Dir.OpenOptions) !std.Io.Dir {
    if (std.fs.path.isAbsolute(path)) {
        return std.Io.Dir.openDirAbsolute(io(), path, opts);
    }
    return std.Io.Dir.cwd().openDir(io(), path, opts);
}

pub fn realpathAlloc(allocator: std.mem.Allocator, path: []const u8) ![:0]u8 {
    return std.Io.Dir.cwd().realPathFileAlloc(io(), path, allocator);
}

pub fn statFile(path: []const u8) !std.Io.File.Stat {
    return std.Io.Dir.cwd().statFile(io(), path, .{});
}

pub fn closeFile(file: std.Io.File) void {
    file.close(io());
}

pub fn closeDir(dir: std.Io.Dir) void {
    dir.close(io());
}

pub fn fileWriteAll(file: std.Io.File, bytes: []const u8) !void {
    return file.writeStreamingAll(io(), bytes);
}

pub fn fileRead(file: std.Io.File, buf: []u8) !usize {
    var bufs = [_][]u8{buf};
    return file.readStreaming(io(), &bufs);
}

pub fn fileReadToEndAlloc(file: std.Io.File, allocator: std.mem.Allocator, max_bytes: usize) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var chunk: [4096]u8 = undefined;
    while (true) {
        const n = try fileRead(file, &chunk);
        if (n == 0) break;
        if (out.items.len + n > max_bytes) return error.FileTooBig;
        try out.appendSlice(allocator, chunk[0..n]);
    }
    return out.toOwnedSlice(allocator);
}

pub fn filePreadAll(file: std.Io.File, buf: []u8, offset: u64) !usize {
    var total: usize = 0;
    while (total < buf.len) {
        var slices = [_][]u8{buf[total..]};
        const n = try file.readPositional(io(), &slices, offset + total);
        if (n == 0) break;
        total += n;
    }
    return total;
}

pub fn filePwriteAll(file: std.Io.File, data: []const u8, offset: u64) !void {
    var written: usize = 0;
    while (written < data.len) {
        const slices = [_][]const u8{data[written..]};
        const n = try file.writePositional(io(), &slices, offset + written);
        if (n == 0) return error.WriteFailed;
        written += n;
    }
}

pub fn fileGetEndPos(file: std.Io.File) !u64 {
    return file.length(io());
}

pub fn fileSetEndPos(file: std.Io.File, pos: u64) !void {
    return file.setLength(io(), pos);
}

pub fn fileSync(file: std.Io.File) !void {
    return file.sync(io());
}

pub fn fileStat(file: std.Io.File) !std.Io.File.Stat {
    return file.stat(io());
}

pub fn fileAppendAll(file: std.Io.File, data: []const u8) !void {
    const end_pos = try file.length(io());
    try filePwriteAll(file, data, end_pos);
}
