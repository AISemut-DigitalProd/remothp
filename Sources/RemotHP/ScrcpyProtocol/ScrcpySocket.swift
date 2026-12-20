import Foundation
import Darwin

public enum ScrcpySocketError: LocalizedError, Sendable {
    case connectFailed(Int32)
    case closed
    case readFailed(Int32)
    case writeFailed(Int32)

    public var errorDescription: String? {
        switch self {
        case .connectFailed(let code):
            return "TCP connect failed (errno \(code): \(String(cString: strerror(code))))"
        case .closed:
            return "TCP socket closed by peer"
        case .readFailed(let code):
            return "TCP read failed (errno \(code): \(String(cString: strerror(code))))"
        case .writeFailed(let code):
            return "TCP write failed (errno \(code): \(String(cString: strerror(code))))"
        }
    }
}

/// Lightweight, low-latency blocking POSIX TCP socket for scrcpy video and control streams.
public final class ScrcpySocket: @unchecked Sendable {
    private let fdLock = NSLock()
    private let writeLock = NSLock()
    private var fd: Int32 = -1

    public init() {}

    deinit {
        close()
    }

    public var isConnected: Bool {
        fdLock.withLock { fd >= 0 }
    }

    public func connect(host: String = "127.0.0.1", port: UInt16) throws {
        let sock = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else {
            throw ScrcpySocketError.connectFailed(errno)
        }

        // Disable Nagle's algorithm for minimal input & video latency
        var one: Int32 = 1
        setsockopt(sock, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
        // Prevent SIGPIPE when peer disconnects
        setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        // Increase receive buffer for smooth high-bitrate video
        var rcvBuf: Int32 = 2 * 1024 * 1024
        setsockopt(sock, SOL_SOCKET, SO_RCVBUF, &rcvBuf, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        inet_pton(AF_INET, host, &addr.sin_addr)

        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(sock, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        if res != 0 {
            let err = errno
            Darwin.close(sock)
            throw ScrcpySocketError.connectFailed(err)
        }

        fdLock.withLock {
            if self.fd >= 0 {
                Darwin.close(self.fd)
            }
            self.fd = sock
        }
    }

    public func readExact(count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        var data = Data(count: count)
        var offset = 0

        try data.withUnsafeMutableBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            while offset < count {
                let currentFD = fdLock.withLock { fd }
                guard currentFD >= 0 else {
                    throw ScrcpySocketError.closed
                }
                let n = Darwin.recv(currentFD, base.advanced(by: offset), count - offset, 0)
                if n == 0 {
                    throw ScrcpySocketError.closed
                } else if n < 0 {
                    let err = errno
                    if err == EINTR { continue }
                    throw ScrcpySocketError.readFailed(err)
                }
                offset += n
            }
        }
        return data
    }

    public func writeAll(_ data: Data) throws {
        guard !data.isEmpty else { return }
        try writeLock.withLock {
            var offset = 0
            try data.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return }
                while offset < data.count {
                    let currentFD = fdLock.withLock { fd }
                    guard currentFD >= 0 else {
                        throw ScrcpySocketError.closed
                    }
                    let n = Darwin.send(currentFD, base.advanced(by: offset), data.count - offset, 0)
                    if n <= 0 {
                        let err = errno
                        if err == EINTR { continue }
                        throw ScrcpySocketError.writeFailed(err)
                    }
                    offset += n
                }
            }
        }
    }

    public func close() {
        fdLock.withLock {
            if fd >= 0 {
                Darwin.shutdown(fd, SHUT_RDWR)
                Darwin.close(fd)
                fd = -1
            }
        }
    }
}
