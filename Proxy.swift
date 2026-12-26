import Foundation
import Darwin

// Only UU's verified domestic services are eligible for the direct path.
let endpoints = [
    "api.nrd.nie.163.com": ["124.160.141.98"],
    "api-dcdn.nrd.nie.163.com": ["202.108.15.155"],
    "api-ipv4.nrd.nie.163.com": ["42.186.144.136"],
    "sig-3303-d.nrd.nie.163.com": ["223.252.194.149"],
    "sig-dcdn-3303-d.nrd.nie.163.com": ["202.108.15.229", "202.108.15.155"],
    "relay-mg-3303-d.nrd.nie.163.com": ["101.71.7.40"],
    "uuyc.163.com": ["59.111.44.89"]
]
let success: [UInt8] = [5,0,0,1,0,0,0,0,0,0]
enum Failure: Error { case disconnected, invalid, unavailable }

func address(_ ip: String, _ port: UInt16, _ action: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
    var value = sockaddr_in()
    value.sin_family = sa_family_t(AF_INET)
    value.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    value.sin_port = port.bigEndian
    value.sin_addr.s_addr = inet_addr(ip)
    return withUnsafePointer(to: &value) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            action($0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
}

final class Stream {
    let fd: Int32
    init(_ fd: Int32) {
        self.fd = fd
        var enabled: Int32 = 1
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &enabled, 4)
        timeout(6000)
    }
    deinit { close(fd) }

    func timeout(_ ms: Int) {
        var value = timeval(tv_sec: ms / 1000, tv_usec: Int32(ms % 1000 * 1000))
        for option in [SO_RCVTIMEO, SO_SNDTIMEO] {
            setsockopt(fd, SOL_SOCKET, option, &value, socklen_t(MemoryLayout<timeval>.size))
        }
    }

    static func dial(_ ip: String, _ port: UInt16) throws -> Stream {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.unavailable }
        let stream = Stream(fd)
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw Failure.unavailable }
        let result = address(ip, port) { connect(fd, $0, $1) }
        if result != 0 {
            guard errno == EINPROGRESS else { throw Failure.unavailable }
            var event = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            var error: Int32 = 0
            var size: socklen_t = 4
            guard poll(&event, 1, 750) > 0,
                  getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0,
                  error == 0 else { throw Failure.unavailable }
        }
        guard fcntl(fd, F_SETFL, 0) == 0 else { throw Failure.unavailable }
        return stream
    }

    func read(_ count: Int) throws -> [UInt8] {
        var data = [UInt8](repeating: 0, count: count)
        try data.withUnsafeMutableBytes { bytes in
            var offset = 0
            while offset < count {
                let n = recv(fd, bytes.baseAddress! + offset, count - offset, 0)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw Failure.disconnected }
                offset += n
            }
        }
        return data
    }

    func write(_ data: [UInt8]) throws {
        try data.withUnsafeBytes { try writeBytes($0) }
    }

    func writeBytes(_ bytes: UnsafeRawBufferPointer) throws {
        var offset = 0
        while offset < bytes.count {
            let n = send(fd, bytes.baseAddress! + offset, bytes.count - offset, 0)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw Failure.disconnected }
            offset += n
        }
    }

    func destination(_ type: UInt8) throws -> [UInt8] {
        switch type {
        case 1: return try read(4)
        case 4: return try read(16)
        case 3:
            let size = try read(1)[0]
            guard size > 0 else { throw Failure.invalid }
            return try [size] + read(Int(size))
        default: throw Failure.invalid
        }
    }

    func relay(to other: Stream) {
        var buffer = [UInt8](repeating: 0, count: 65536)
        do {
            while true {
                let n = recv(fd, &buffer, 65536, 0)
                if n == 0 { shutdown(other.fd, SHUT_WR); return }
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw Failure.disconnected }
                try buffer.withUnsafeBytes { try other.writeBytes(UnsafeRawBufferPointer(rebasing: $0[..<n])) }
            }
        } catch {
            shutdown(fd, SHUT_RDWR)
            shutdown(other.fd, SHUT_RDWR)
        }
    }
}

func fallback(_ request: [UInt8]) throws -> Stream {
    // A listener on the fallback port alone must not opt the user in.
    guard (try? Rules.load().warp) == true else { throw Failure.unavailable }
    let remote = try Stream.dial("127.0.0.1", 18797)
    remote.timeout(12000)
    try remote.write([5,1,0])
    guard try remote.read(2) == [5,0] else { throw Failure.unavailable }
    try remote.write(request)
    let reply = try remote.read(4)
    guard reply[0] == 5, reply[1] == 0 else { throw Failure.unavailable }
    _ = try remote.destination(reply[3])
    _ = try remote.read(2)
    return remote
}

func negotiate(_ client: Stream) throws -> Stream {
    let greeting = try client.read(2)
    guard greeting[0] == 5, try client.read(Int(greeting[1])).contains(0) else {
        try client.write([5,255])
        throw Failure.invalid
    }
    try client.write([5,0])
    let head = try client.read(4)
    guard head.prefix(3) == [5,1,0] else {
        try client.write([5,7] + success.dropFirst(2))
        throw Failure.invalid
    }
    let destination = try client.destination(head[3])
    let port = try client.read(2)
    let request = head + destination + port
    let name = String(decoding: destination.dropFirst(), as: UTF8.self).lowercased()
    guard head[3] == 3, port == [1,187], let ips = endpoints[name] else {
        guard let remote = try? fallback(request) else {
            try client.write([5,4] + success.dropFirst(2))
            throw Failure.unavailable
        }
        try client.write(success)
        return remote
    }
    try client.write(success)
    var hello = try client.read(5)
    let size = Int(hello[3]) * 256 + Int(hello[4])
    if hello[0] == 22 && (1...16384).contains(size) {
        hello += try client.read(size)
        if hello[5] == 1 {
            for (ip, offset, pause) in [(ips[0], 1, 10000), (ips.last!, 5, 45000)] {
                let remote: Stream
                let reply: [UInt8]
                do {
                    remote = try Stream.dial(ip, 443)
                    remote.timeout(750)
                    try remote.write(Array(hello.prefix(offset)))
                    usleep(useconds_t(pause))
                    try remote.write(Array(hello.dropFirst(offset)))
                    reply = try remote.read(5)
                    guard reply[0] == 22 else { continue }
                } catch { continue }
                try client.write(reply)
                return remote
            }
        }
    }
    let remote = try fallback(request)
    try remote.write(hello)
    return remote
}

func serve(_ client: Stream) {
    guard let remote = try? negotiate(client) else { return }
    client.timeout(0)
    remote.timeout(0)
    let group = DispatchGroup()
    DispatchQueue.global().async(group: group) { client.relay(to: remote) }
    remote.relay(to: client)
    group.wait()
}

@main
struct LocalProxy {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        let port = CommandLine.arguments.dropFirst().first.flatMap(UInt16.init) ?? 18802
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        var reuse: Int32 = 1
        setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &reuse, 4)
        guard address("127.0.0.1", port, { bind(listener, $0, $1) }) == 0, listen(listener, 128) == 0 else {
            perror("UU local SOCKS")
            exit(1)
        }
        while true {
            let fd = accept(listener, nil, nil)
            if fd < 0 {
                if errno == EINTR { continue }
                exit(1)
            }
            DispatchQueue.global().async { serve(Stream(fd)) }
        }
    }
}
