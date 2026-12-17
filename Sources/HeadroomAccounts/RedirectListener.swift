import Foundation
import HeadroomCore
#if canImport(Network)
import Network
#elseif os(Windows)
import WinSDK
#endif

/// The listener on localhost that a sign-in's redirect comes back to.
/// Loopback only, so nothing off the device can reach it.
@MainActor
final class RedirectListener {
    /// The HTTP response to a request, by its target, such as
    /// "/callback?code=…&state=…". Nil answers 404, as for a favicon.
    private let respond: (String) -> String?

    init(respond: @escaping (String) -> String?) {
        self.respond = respond
    }

    #if canImport(Network)
    private var listener: NWListener?

    /// Starts on `port`, or any free one, and returns the port it got.
    func start(on port: UInt16?) async -> Result<UInt16, FetchFailure> {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters, on: port.flatMap { NWEndpoint.Port(rawValue: $0) } ?? .any) else {
            return .failure(FetchFailure("Could not listen for the sign-in redirect"))
        }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.serve(connection) }
        }
        return await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: listener.port.map { .success($0.rawValue) } ?? .failure(FetchFailure("No port to listen on")))
                // Waiting is for a port it can't have yet, which for a
                // sign-in under way is as good as failed.
                case .failed, .cancelled, .waiting:
                    listener.stateUpdateHandler = nil
                    let busy = port.map { "Port \($0) is busy, so the sign-in redirect can't be received" }
                    continuation.resume(returning: .failure(FetchFailure(busy ?? "Could not listen for the sign-in redirect")))
                default:
                    break
                }
            }
            listener.start(queue: .main)
        }
    }

    /// Frees the port now, for a sign-in started right after.
    func cancel() {
        listener?.cancel()
        listener = nil
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: .main)
        read(connection, received: Data())
    }

    /// Reads until the request line is in, which can take more than one
    /// packet, then answers it.
    private func read(_ connection: NWConnection, received: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                let received = received + (data ?? Data())
                let lineEnd = received.range(of: Data("\r\n".utf8))
                if lineEnd == nil, !isComplete, error == nil, received.count < 64 * 1024 {
                    self?.read(connection, received: received)
                    return
                }
                // "GET /callback?code=…&state=… HTTP/1.1"
                let requestLine = String(decoding: received[..<(lineEnd?.lowerBound ?? received.endIndex)], as: UTF8.self)
                let parts = requestLine.split(separator: " ")
                let response = parts.count >= 2 ? self?.respond(String(parts[1])) : nil
                let sent = response ?? "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(sent.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }
    #elseif os(Windows)
    private static let winsockInitialized: Bool = {
        var wsa = WSADATA()
        return WSAStartup(WORD(0x0202), &wsa) == 0
    }()

    private var listenSocket: SOCKET = INVALID_SOCKET

    func start(on port: UInt16?) async -> Result<UInt16, FetchFailure> {
        guard Self.winsockInitialized else {
            return .failure(FetchFailure("Could not initialize Winsock"))
        }
        let sock = WinSDK.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP.rawValue)
        guard sock != INVALID_SOCKET else {
            return .failure(FetchFailure("Could not listen for the sign-in redirect"))
        }

        // Prevent another process from stealing the loopback callback port.
        var exclusive: Int32 = 1
        let soExclusiveAddrUse: Int32 = ~SO_REUSEADDR
        withUnsafePointer(to: &exclusive) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<Int32>.size) {
                _ = setsockopt(sock, SOL_SOCKET, soExclusiveAddrUse, $0, Int32(MemoryLayout<Int32>.size))
            }
        }

        var addr = sockaddr_in()
        addr.sin_family = ADDRESS_FAMILY(AF_INET)
        addr.sin_addr.S_un.S_addr = htonl(u_long(INADDR_LOOPBACK))
        addr.sin_port = htons(port ?? 0)

        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                WinSDK.bind(sock, $0, Int32(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            closesocket(sock)
            let busy = port.map { "Port \($0) is busy, so the sign-in redirect can't be received" }
            return .failure(FetchFailure(busy ?? "Could not listen for the sign-in redirect"))
        }

        guard WinSDK.listen(sock, 8) == 0 else {
            closesocket(sock)
            return .failure(FetchFailure("Could not listen for the sign-in redirect"))
        }

        var actual = sockaddr_in()
        var actualLen = Int32(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(sock, $0, &actualLen)
            }
        }
        let boundPort = ntohs(actual.sin_port)
        listenSocket = sock

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.acceptLoop(sock: sock)
        }
        return .success(boundPort)
    }

    func cancel() {
        if listenSocket != INVALID_SOCKET {
            let s = listenSocket
            listenSocket = INVALID_SOCKET
            closesocket(s)
        }
    }

    nonisolated private func acceptLoop(sock: SOCKET) {
        while true {
            let client = WinSDK.accept(sock, nil, nil)
            if client == INVALID_SOCKET { break }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.serveClient(client)
            }
        }
    }

    nonisolated private func serveClient(_ client: SOCKET) {
        defer { closesocket(client) }
        var timeoutMs: DWORD = 5000
        withUnsafePointer(to: &timeoutMs) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<DWORD>.size) {
                _ = setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, $0, Int32(MemoryLayout<DWORD>.size))
            }
        }

        var received = Data()
        var buf = [CChar](repeating: 0, count: 4096)
        let crlf = Data("\r\n".utf8)
        let headerEnd = Data("\r\n\r\n".utf8)
        // Drain full HTTP headers so browsers with large localhost cookies
        // don't see a TCP reset when we close the socket.
        while received.count < 64 * 1024 {
            let n = recv(client, &buf, Int32(buf.count), 0)
            if n <= 0 { break }
            buf.withUnsafeBytes { raw in
                received.append(contentsOf: raw[0..<Int(n)])
            }
            if received.range(of: headerEnd) != nil { break }
        }

        let lineEnd = received.range(of: crlf)?.lowerBound ?? received.endIndex
        let requestLine = String(decoding: received[..<lineEnd], as: UTF8.self)
        let parts = requestLine.split(separator: " ")
        let target = parts.count >= 2 ? String(parts[1]) : nil

        let sem = DispatchSemaphore(value: 0)
        var reply: String?
        if let target {
            Task { @MainActor [weak self] in
                reply = self?.respond(target)
                sem.signal()
            }
            sem.wait()
        }

        let sent = reply ?? "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        let bytes = Array(sent.utf8)
        bytes.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: CChar.self) else { return }
            var offset = 0
            while offset < bytes.count {
                let n = WinSDK.send(client, base.advanced(by: offset), Int32(bytes.count - offset), 0)
                if n <= 0 { break }
                offset += Int(n)
            }
        }
        _ = WinSDK.shutdown(client, SD_SEND)
    }
    #endif
}
