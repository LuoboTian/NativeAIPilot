#if DEBUG && NAP_DEVICE_QA && os(iOS) && !targetEnvironment(simulator)
import Foundation
import Darwin

/// Single connection from the paired Mac through USB, never a LAN endpoint.
/// All I/O is nonblocking. Keep only one outstanding command and cap frames.
@MainActor final class DeviceStream {
    private var fd: Int32 = -1
    private var pending = Data()
    private var buffer = [UInt8](repeating: 0, count: 8192)
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func close() {
        if fd >= 0 { Darwin.close(fd); fd = -1 }
    }

    func open(id: String, ticket: String) async throws {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        guard listener >= 0 else { throw URLError(.cannotConnectToHost) }
        defer { Darwin.close(listener) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        var size = socklen_t(address.sin_len)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, size) == 0 && listen(listener, 1) == 0 &&
                getsockname(listener, $0, &size) == 0
            }
        }
        guard bound, fcntl(listener, F_SETFL, O_NONBLOCK) == 0 else { throw URLError(.cannotCreateFile) }
        let port = FileManager.default.temporaryDirectory.appendingPathComponent("nap-port-" + id)
        try Data(String(UInt16(bigEndian: address.sin_port)).utf8).write(to: port, options: [.atomic, .completeFileProtection])
        defer { try? FileManager.default.removeItem(at: port) }
        let deadline = now + 12
        while now < deadline {
            try Task.checkCancellation()
            fd = accept(listener, nil, nil)
            if fd >= 0 { break }
            guard errno == EAGAIN || errno == EINTR else { throw URLError(.cannotConnectToHost) }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        var one: Int32 = 1
        guard fd >= 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, 4) == 0,
              setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, 4) == 0
        else { throw URLError(.cannotConnectToHost) }
        while now < deadline {
            if let hello = try receive() {
                guard hello["ticket"] as? String == ticket, hello["sessionId"] as? String == id
                else { throw URLError(.userAuthenticationRequired) }
                try await send(["ready": id])
                return
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        throw URLError(.timedOut)
    }

    func receive() throws -> [String: Any]? {
        if !pending.contains(10) {
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n < 0 && (errno == EAGAIN || errno == EINTR) { return nil }
            guard n > 0, pending.count + n <= 16384 else { throw URLError(.networkConnectionLost) }
            pending.append(contentsOf: buffer.prefix(n))
        }
        guard let end = pending.firstIndex(of: 10) else { return nil }
        defer { pending.removeSubrange(...end) }
        guard let value = try JSONSerialization.jsonObject(with: pending[..<end]) as? [String: Any]
        else { throw URLError(.badServerResponse) }
        return value
    }

    func send(_ message: [String: Any]) async throws {
        var data = try JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes])
        guard data.count <= 262144 else { throw URLError(.dataLengthExceedsMaximum) }
        data.append(10)
        let deadline = now + 2
        var offset = 0
        while offset < data.count {
            try Task.checkCancellation()
            guard now < deadline else { throw URLError(.timedOut) }
            let n = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress!.advanced(by: offset), $0.count - offset) }
            if n > 0 { offset += n; continue }
            guard n < 0 && (errno == EAGAIN || errno == EINTR) else { throw URLError(.networkConnectionLost) }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
    }
}
#endif
