import Foundation
import Network
import Observation

/// Serves the shared songs on the local network while the share screen is
/// open, and announces itself with Bonjour so a 6-digit code finds it.
///
///   GET /<token>/list           the whole share as JSON (every song)
///   GET /<token>/song/<index>   the song's audio file
///   GET /<token>/cover/<index>  the song's cover, when it has one
@MainActor @Observable
final class EchoShareServer {
    static let serviceType = "_echoshare._tcp"

    private(set) var host: EchoSharePayload.Host?
    private(set) var code = ""
    private(set) var sent = 0
    private(set) var failed = false

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private let queue = DispatchQueue(label: "echo.share.server", qos: .userInitiated)

    /// What a connection may read; built once, then only read on the server's queue.
    private struct Catalog: Sendable {
        struct Entry: Sendable {
            let file: URL
            let ext: String
            let songID: UUID
        }
        let token: String
        let list: Data
        let entries: [Entry]
    }

    func start(subject: EchoShareSubject, songs: [Song]) {
        stop()
        let token = Self.randomToken()
        code = String(format: "%06d", Int.random(in: 0...999_999))
        let library = MusicLibraryManager.shared
        let entries = songs.compactMap { song -> Catalog.Entry? in
            guard let file = library.getURL(for: song), FileManager.default.fileExists(atPath: file.path) else { return nil }
            return Catalog.Entry(file: file, ext: file.pathExtension.lowercased(), songID: song.id)
        }
        // Only songs whose file is here are offered for direct transfer; the list keeps their order.
        let served = songs.filter { song in entries.contains { $0.songID == song.id } }
        guard !served.isEmpty, let list = try? JSONEncoder().encode(subject.payload(songs: served)) else {
            failed = true
            return
        }
        let catalog = Catalog(token: token, list: list, entries: entries)
        do {
            let parameters = NWParameters.tcp
            parameters.includePeerToPeer = true
            let listener = try NWListener(using: parameters)
            self.listener = listener
            listener.newConnectionHandler = { [weak self] connection in
                Self.serve(connection, catalog: catalog, queue: self?.queue ?? .global()) {
                    Task { @MainActor in self?.sent += 1 }
                }
            }
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in self?.update(state, token: token) }
            }
            listener.start(queue: queue)
        } catch {
            failed = true
        }
    }

    private func update(_ state: NWListener.State, token: String) {
        switch state {
        case .ready:
            guard let port = listener?.port?.rawValue else { return }
            let addresses = Self.localAddresses()
            guard !addresses.isEmpty else { failed = true; return }
            let host = EchoSharePayload.Host(addresses: addresses, port: Int(port), token: token)
            self.host = host
            // The code is looked up with Bonjour; the TXT record says where to go.
            let txt = NWTXTRecord([
                "code": code,
                "a": addresses.joined(separator: ","),
                "p": String(port),
                "k": token
            ])
            listener?.service = NWListener.Service(name: "Echo \(code)", type: Self.serviceType, txtRecord: txt)
        case .failed:
            failed = true
            host = nil
        default:
            break
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        host = nil
        sent = 0
        failed = false
    }

    // MARK: Serving (on the server's queue)

    private nonisolated static func serve(_ connection: NWConnection, catalog: Catalog, queue: DispatchQueue, sentSong: @escaping @Sendable () -> Void) {
        connection.start(queue: queue)
        receiveRequest(connection, buffer: Data()) { path in
            guard let path else { connection.cancel(); return }
            let parts = path.split(separator: "/").map(String.init)
            guard parts.count >= 2, parts[0] == catalog.token else {
                respond(connection, status: "404 Not Found", type: "text/plain", body: Data("Not found".utf8))
                return
            }
            switch parts[1] {
            case "list":
                respond(connection, status: "200 OK", type: "application/json", body: catalog.list)
            case "song" where parts.count == 3:
                guard let index = Int(parts[2]), catalog.entries.indices.contains(index) else {
                    respond(connection, status: "404 Not Found", type: "text/plain", body: Data("Not found".utf8)); return
                }
                let entry = catalog.entries[index]
                stream(connection, file: entry.file, type: mime(entry.ext), ext: entry.ext, done: sentSong)
            case "cover" where parts.count == 3:
                guard let index = Int(parts[2]), catalog.entries.indices.contains(index),
                      let data = SongArtworkStore.shared.data(for: catalog.entries[index].songID, kind: .cover) else {
                    respond(connection, status: "404 Not Found", type: "text/plain", body: Data("Not found".utf8)); return
                }
                respond(connection, status: "200 OK", type: data.starts(with: [0x89, 0x50]) ? "image/png" : "image/jpeg", body: data)
            default:
                respond(connection, status: "404 Not Found", type: "text/plain", body: Data("Not found".utf8))
            }
        }
    }

    private nonisolated static func receiveRequest(_ connection: NWConnection, buffer: Data, completion: @escaping @Sendable (String?) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, complete, error in
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                let line = head.split(separator: "\r\n").first.map(String.init) ?? ""
                let fields = line.split(separator: " ")
                guard fields.count >= 2, fields[0] == "GET" else { completion(nil); return }
                let target = String(fields[1]).split(separator: "?").first.map(String.init) ?? ""
                completion(target.removingPercentEncoding ?? target)
            } else if error != nil || complete || buffer.count > 65_536 {
                completion(nil)
            } else {
                receiveRequest(connection, buffer: buffer, completion: completion)
            }
        }
    }

    private nonisolated static func header(status: String, type: String, length: Int, extra: String = "") -> Data {
        Data(("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(length)\r\n"
              + "Access-Control-Allow-Origin: *\r\nAccess-Control-Expose-Headers: X-Echo-Extension\r\n"
              + extra + "Connection: close\r\n\r\n").utf8)
    }

    private nonisolated static func respond(_ connection: NWConnection, status: String, type: String, body: Data) {
        var data = header(status: status, type: type, length: body.count)
        data.append(body)
        connection.send(content: data, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
    }

    /// Sends a file in pieces, so a long album never sits in memory.
    private nonisolated static func stream(_ connection: NWConnection, file: URL, type: String, ext: String, done: @escaping @Sendable () -> Void) {
        guard let handle = try? FileHandle(forReadingFrom: file),
              let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue else {
            respond(connection, status: "404 Not Found", type: "text/plain", body: Data("Not found".utf8))
            return
        }
        connection.send(content: header(status: "200 OK", type: type, length: size, extra: "X-Echo-Extension: \(ext)\r\n"),
                        completion: .contentProcessed { error in
            if error != nil { try? handle.close(); connection.cancel(); return }
            sendChunk(connection, handle: handle, done: done)
        })
    }

    private nonisolated static func sendChunk(_ connection: NWConnection, handle: FileHandle, done: @escaping @Sendable () -> Void) {
        let chunk = (try? handle.read(upToCount: 256 * 1024)) ?? nil
        guard let chunk, !chunk.isEmpty else {
            try? handle.close()
            connection.send(content: nil, isComplete: true, completion: .contentProcessed { _ in
                connection.cancel()
                done()
            })
            return
        }
        connection.send(content: chunk, completion: .contentProcessed { error in
            if error != nil { try? handle.close(); connection.cancel(); return }
            sendChunk(connection, handle: handle, done: done)
        })
    }

    private nonisolated static func mime(_ ext: String) -> String {
        switch ext {
        case "mp3": "audio/mpeg"
        case "m4a", "mp4", "aac": "audio/mp4"
        case "flac": "audio/flac"
        case "wav": "audio/wav"
        case "ogg", "opus": "audio/ogg"
        case "aif", "aiff": "audio/aiff"
        default: "application/octet-stream"
        }
    }

    // MARK: Helpers

    private static func randomToken() -> String {
        let letters = Array("abcdefghijkmnpqrstuvwxyz23456789")
        return String((0..<16).map { _ in letters.randomElement()! })
    }

    /// IPv4 addresses on Wi-Fi and Personal Hotspot.
    nonisolated static func localAddresses() -> [String] {
        var result: [String] = []
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return [] }
        defer { freeifaddrs(pointer) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = entry.pointee
            guard let address = interface.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  (interface.ifa_flags & UInt32(IFF_UP)) != 0, (interface.ifa_flags & UInt32(IFF_LOOPBACK)) == 0 else { continue }
            let name = String(cString: interface.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let text = String(cString: host)
                if !text.hasPrefix("169.254."), !result.contains(text) { result.append(text) }
            }
        }
        return result.sorted { ($0.hasPrefix("192.168.") ? 0 : 1) < ($1.hasPrefix("192.168.") ? 0 : 1) }
    }
}

/// Finds a phone sharing with a 6-digit code on the same network.
@MainActor
final class EchoShareFinder {
    private var browser: NWBrowser?

    func find(code: String, timeout: Duration = .seconds(8)) async -> EchoSharePayload.Host? {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: EchoShareServer.serviceType, domain: nil), using: .tcp)
        self.browser = browser
        defer { browser.cancel(); self.browser = nil }
        return await withCheckedContinuation { continuation in
            let once = Once()
            browser.browseResultsChangedHandler = { results, _ in
                for result in results {
                    guard case .bonjour(let txt) = result.metadata, txt["code"] == code,
                          let port = txt["p"].flatMap(Int.init), let token = txt["k"] else { continue }
                    let addresses = (txt["a"] ?? "").split(separator: ",").map(String.init)
                    guard !addresses.isEmpty else { continue }
                    if once.claim() { continuation.resume(returning: .init(addresses: addresses, port: port, token: token)) }
                    return
                }
            }
            browser.stateUpdateHandler = { state in
                if case .failed = state, once.claim() { continuation.resume(returning: nil) }
            }
            browser.start(queue: .main)
            Task {
                try? await Task.sleep(for: timeout)
                if once.claim() { continuation.resume(returning: nil) }
            }
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }
}
