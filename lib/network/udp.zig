const std = @import("std");
const Allocator = std.mem.Allocator;
const posix = std.posix;
const compat = @import("../compat.zig");
pub const Address = compat.Address;

fn resolveAddress(allocator: Allocator, name: []const u8, port: u16) !Address {
    return compat.resolveAddress(allocator, name, port);
}

/// UDP socket for SSH/QUIC initial key exchange
pub const UdpSocket = struct {
    socket: std.posix.socket_t,
    address: Address,
    allocator: Allocator,
    is_server: bool,

    const Self = @This();
    const socket_buffer_bytes: u32 = 4 * 1024 * 1024;

    pub fn initClient(
        allocator: Allocator,
        server_address: []const u8,
        server_port: u16,
    ) !Self {
        const address = try resolveAddress(allocator, server_address, server_port);

        const sock = try compat.socket(
            address.any.family,
            std.posix.SOCK.DGRAM,
            std.posix.IPPROTO.UDP,
        );
        errdefer compat.closeFd(sock);

        try configureSocket(sock);

        return Self{
            .socket = sock,
            .address = address,
            .allocator = allocator,
            .is_server = false,
        };
    }

    pub fn initServer(
        allocator: Allocator,
        listen_address: []const u8,
        listen_port: u16,
    ) !Self {
        const address = try resolveAddress(allocator, listen_address, listen_port);

        const sock = try compat.socket(
            address.any.family,
            std.posix.SOCK.DGRAM,
            std.posix.IPPROTO.UDP,
        );
        errdefer compat.closeFd(sock);

        try configureSocket(sock);

        const reuse_addr: u32 = 1;
        try compat.setsockopt(sock, std.posix.SOL.SOCKET, std.posix.SO.REUSEADDR, std.mem.asBytes(&reuse_addr));
        try compat.setsockopt(sock, std.posix.SOL.SOCKET, std.posix.SO.REUSEPORT, std.mem.asBytes(&reuse_addr));

        try compat.bind(sock, &address.any, address.getOsSockLen());

        return Self{
            .socket = sock,
            .address = address,
            .allocator = allocator,
            .is_server = true,
        };
    }

    pub fn deinit(self: *Self) void {
        compat.closeFd(self.socket);
    }

    pub fn send(self: *Self, data: []const u8) !void {
        const bytes_sent = try compat.sendto(
            self.socket,
            data,
            0,
            &self.address.any,
            self.address.getOsSockLen(),
        );

        if (bytes_sent != data.len) {
            return error.PartialSend;
        }
    }

    pub fn receive(self: *Self, max_size: usize) ![]u8 {
        const buffer = try self.allocator.alloc(u8, max_size);
        errdefer self.allocator.free(buffer);

        const bytes_received = try compat.recv(self.socket, buffer, 0);

        if (bytes_received < max_size) {
            const resized = try self.allocator.realloc(buffer, bytes_received);
            return resized;
        }

        return buffer;
    }

    pub fn receiveWithTimeout(
        self: *Self,
        max_size: usize,
        timeout_ms: u64,
    ) !?[]u8 {
        const timeout = std.posix.timeval{
            .sec = @intCast(timeout_ms / 1000),
            .usec = @intCast((timeout_ms % 1000) * 1000),
        };

        try compat.setsockopt(
            self.socket,
            std.posix.SOL.SOCKET,
            std.posix.SO.RCVTIMEO,
            std.mem.asBytes(&timeout),
        );

        return self.receive(max_size) catch |err| {
            if (err == error.WouldBlock) {
                return null;
            }
            return err;
        };
    }

    pub fn receiveFrom(self: *Self, max_size: usize) !struct {
        data: []u8,
        sender: Address,
    } {
        const buffer = try self.allocator.alloc(u8, max_size);
        errdefer self.allocator.free(buffer);

        var sender_addr = std.mem.zeroes(std.posix.sockaddr.storage);
        var sender_len: std.posix.socklen_t = @sizeOf(std.posix.sockaddr.storage);

        const bytes_received = try compat.recvfrom(
            self.socket,
            buffer,
            0,
            @ptrCast(&sender_addr),
            &sender_len,
        );

        const data = try self.allocator.realloc(buffer, bytes_received);
        const sender = Address.initPosix(@ptrCast(&sender_addr));

        return .{
            .data = data,
            .sender = sender,
        };
    }

    fn configureSocket(sock: std.posix.socket_t) !void {
        try compat.setsockopt(sock, std.posix.SOL.SOCKET, std.posix.SO.RCVBUF, std.mem.asBytes(&socket_buffer_bytes));
        try compat.setsockopt(sock, std.posix.SOL.SOCKET, std.posix.SO.SNDBUF, std.mem.asBytes(&socket_buffer_bytes));
    }

    pub fn sendTo(self: *Self, data: []const u8, destination: Address) !void {
        const bytes_sent = try compat.sendto(
            self.socket,
            data,
            0,
            &destination.any,
            destination.getOsSockLen(),
        );

        if (bytes_sent != data.len) {
            return error.PartialSend;
        }
    }
};

/// SSH/QUIC key exchange over UDP
pub const KeyExchangeTransport = struct {
    socket: UdpSocket,
    allocator: Allocator,

    const Self = @This();

    pub fn initClient(
        allocator: Allocator,
        server_address: []const u8,
        server_port: u16,
    ) !Self {
        const sock = try UdpSocket.initClient(allocator, server_address, server_port);

        return Self{
            .socket = sock,
            .allocator = allocator,
        };
    }

    pub fn initServer(
        allocator: Allocator,
        listen_address: []const u8,
        listen_port: u16,
    ) !Self {
        const sock = try UdpSocket.initServer(allocator, listen_address, listen_port);

        return Self{
            .socket = sock,
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *Self) void {
        self.socket.deinit();
    }

    pub fn sendInit(self: *Self, init_data: []const u8) !void {
        try self.socket.send(init_data);
        std.log.info("Sent SSH_QUIC_INIT ({any} bytes)", .{init_data.len});
    }

    pub fn receiveReply(self: *Self, timeout_ms: u64) ![]u8 {
        const max_size = 65536;
        const data = (try self.socket.receiveWithTimeout(max_size, timeout_ms)) orelse
            return error.ReceiveTimeout;

        std.log.info("Received SSH_QUIC_REPLY ({any} bytes)", .{data.len});
        return data;
    }

    pub fn receiveInit(self: *Self) !struct {
        init_data: []u8,
        client_address: Address,
    } {
        const constants = @import("../common/constants.zig");
        const max_size = 2048;
        const min_init_size = 1200;

        while (true) {
            const result = try self.socket.receiveFrom(max_size);

            if (result.data.len < min_init_size or
                result.data[0] != @intFromEnum(constants.PacketType.ssh_quic_init))
            {
                self.allocator.free(result.data);
                continue;
            }

            std.log.info("Received SSH_QUIC_INIT from {any} ({any} bytes)", .{
                result.sender,
                result.data.len,
            });

            return .{
                .init_data = result.data,
                .client_address = result.sender,
            };
        }
    }

    pub fn sendReply(self: *Self, reply_data: []const u8, client_address: Address) !void {
        try self.socket.sendTo(reply_data, client_address);
        std.log.info("Sent SSH_QUIC_REPLY to {any} ({any} bytes)", .{
            client_address,
            reply_data.len,
        });
    }
};

test "UdpSocket - client initialization" {
    const testing = std.testing;
    const allocator = testing.allocator;

    var sock = UdpSocket.initClient(allocator, "127.0.0.1", 2222) catch |err| {
        std.debug.print("Skipping test (network unavailable): {}\n", .{err});
        return error.SkipZigTest;
    };
    defer sock.deinit();
}

test "KeyExchangeTransport - initialization" {
    const testing = std.testing;
    const allocator = testing.allocator;

    var transport = KeyExchangeTransport.initClient(allocator, "127.0.0.1", 2222) catch |err| {
        std.debug.print("Skipping test (network unavailable): {}\n", .{err});
        return error.SkipZigTest;
    };
    defer transport.deinit();
}

test "UdpSocket - client initialization resolves hostnames" {
    const testing = std.testing;
    const allocator = testing.allocator;

    var sock = UdpSocket.initClient(allocator, "localhost", 2222) catch |err| {
        std.debug.print("Skipping test (hostname resolution unavailable): {}\n", .{err});
        return error.SkipZigTest;
    };
    defer sock.deinit();
}
