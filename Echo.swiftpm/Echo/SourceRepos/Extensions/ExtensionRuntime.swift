import CryptoKit
import Foundation
import JavaScriptCore

/// Runs one extension's JavaScript in its own JavaScriptCore context.
///
/// The script is an interpreted, sandboxed program: it has no access to the
/// device except through `ExtensionPrelude`'s host functions, which Echo
/// answers here — network requests only to the hosts the manifest lists
/// (https, http only when it asks for it), its own storage file, its own
/// Keychain entries, and file access only inside its own folder, and only
/// for extensions that may download. No native code is ever loaded.
final class ExtensionRuntime: @unchecked Sendable {
    enum RuntimeError: LocalizedError, Equatable {
        case loadFailed(String)
        case notRegistered
        case missingFunction(String)
        case script(String)
        case timedOut
        case stopped

        var errorDescription: String? {
            switch self {
            case .loadFailed(let message): return String(format: String(localized: "extensions_error_load"), message)
            case .notRegistered: return String(localized: "extensions_error_not_registered")
            case .missingFunction(let name): return String(format: String(localized: "extensions_error_missing_function"), name)
            case .script(let message): return message
            case .timedOut: return String(localized: "extensions_error_timeout")
            case .stopped: return String(localized: "extensions_error_stopped")
            }
        }
    }

    struct LogLine: Identifiable, Hashable, Sendable {
        let id = UUID()
        let date: Date
        let level: String
        let message: String
    }

    let id: String
    let manifest: ExtensionManifest
    /// Functions the script registered.
    private(set) var exports: [String] = []
    /// Set when a call ran past its time: the context may still be busy, so it is not used again.
    private(set) var isStalled = false

    private let queue: DispatchQueue
    private var context: JSContext?
    private let session: URLSession
    private let allowsFiles: Bool
    private let allowHTTP: Bool
    private let allowedHosts: [String]
    private let storageURL: URL
    private let filesURL: URL
    private var storage: [String: Any]
    private var exception: String?

    private let logLock = NSLock()
    private var logLines: [LogLine] = []
    static let maximumLogLines = 300
    static let maximumResponseSize = 40_000_000

    /// - Parameters:
    ///   - allowsFiles: whether the extension may write files (downloads) in its own folder.
    ///   - extraHosts: hosts from settings marked `grantsNetwork` (a server address).
    init(id: String, manifest: ExtensionManifest, script: String, allowsFiles: Bool,
         extraHosts: [String] = [], directory: URL? = nil, configuration base: URLSessionConfiguration? = nil) throws {
        self.id = id
        self.manifest = manifest
        self.allowsFiles = allowsFiles
        self.allowHTTP = manifest.permissions?.allowHttp == true
        self.allowedHosts = ((manifest.permissions?.network ?? []) + extraHosts).compactMap(Self.hostPattern)
        let folder = directory ?? ExtensionFiles.directory(for: id)
        self.storageURL = folder.appendingPathComponent("storage.json")
        self.filesURL = folder.appendingPathComponent("files", isDirectory: true)
        self.storage = (try? Data(contentsOf: storageURL))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        self.queue = DispatchQueue(label: "echo.extension.\(id)", qos: .userInitiated)

        let configuration = (base?.copy() as? URLSessionConfiguration) ?? .ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 300
        configuration.httpCookieAcceptPolicy = .always
        configuration.httpShouldSetCookies = true
        let hosts = allowedHosts, http = allowHTTP
        self.session = URLSession(configuration: configuration,
                                  delegate: RedirectGuard { Self.isAllowed($0, hosts: hosts, allowHTTP: http) },
                                  delegateQueue: nil)

        try queue.sync { try load(script) }
    }

    deinit {
        session.invalidateAndCancel()
    }

    var log: [LogLine] {
        logLock.lock(); defer { logLock.unlock() }
        return logLines
    }

    /// Values (the user's passwords, keys) that never appear in the log.
    private var secretValues: [String] = []

    func hideInLog(_ values: [String]) {
        logLock.lock(); defer { logLock.unlock() }
        secretValues = values.filter { !$0.isEmpty }
    }

    /// A download context's lines also go to the extension's main log, which Sources shows.
    private weak var logTarget: ExtensionRuntime?

    func forwardLog(to target: ExtensionRuntime) {
        logLock.lock(); defer { logLock.unlock() }
        logTarget = target
    }

    func record(_ level: String, _ message: String) {
        logLock.lock()
        let text = Self.redacted(String(message.prefix(2000)), secrets: secretValues)
        logLines.append(LogLine(date: Date(), level: level, message: text))
        if logLines.count > Self.maximumLogLines { logLines.removeFirst(logLines.count - Self.maximumLogLines) }
        let target = logTarget
        logLock.unlock()
        target?.record(level, text)
    }

    func has(_ function: String) -> Bool { exports.contains(function) }

    private static let credentialPattern = try? NSRegularExpression(
        pattern: #"(?i)((?:api[_-]?key|access[_-]?token|refresh[_-]?token|id[_-]?token|token|password|passwd|pwd|secret|client[_-]?secret|signature|sig|authorization|auth|x-emby-token|x-mediabrowser-token|session[_-]?id|cookie)["']?\s*[=:]\s*["']?(?:bearer\s+|basic\s+)?)([^&\s"',;}\]]+)"#)
    private static let bearerPattern = try? NSRegularExpression(pattern: #"(?i)\b(bearer|basic)\s+[A-Za-z0-9\-._~+/=]{8,}"#)

    /// A log line without credentials: `api_key=…`, `"token": "…"`, `Bearer …`
    /// and the user's secret settings are replaced.
    static func redacted(_ message: String, secrets: [String] = []) -> String {
        var text = message
        for secret in secrets where secret.count >= 4 {
            text = text.replacingOccurrences(of: secret, with: "••••")
        }
        if let pattern = credentialPattern {
            text = pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1••••")
        }
        if let pattern = bearerPattern {
            text = pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1 ••••")
        }
        return text
    }

    // MARK: Loading

    private func load(_ script: String) throws {
        guard let context = JSContext(virtualMachine: JSVirtualMachine()) else {
            throw RuntimeError.loadFailed("JavaScriptCore")
        }
        context.name = "Echo extension \(id)"
        context.exceptionHandler = { [weak self] _, value in
            let message = value?.toString() ?? "Unknown error"
            let line = value?.objectForKeyedSubscript("line")?.toString()
            self?.exception = line.map { $0 == "undefined" ? message : "\(message) (line \($0))" } ?? message
        }
        let host: @convention(block) (String, String) -> String = { [weak self] name, arguments in
            self?.answer(name, arguments) ?? "null"
        }
        context.setObject(host, forKeyedSubscript: "__echoHost" as NSString)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        context.setObject(version, forKeyedSubscript: "__echoAppVersion" as NSString)
        self.context = context

        context.evaluateScript(ExtensionPrelude.source, withSourceURL: URL(string: "echo://prelude.js"))
        if let error = takeException() { throw RuntimeError.loadFailed("prelude: \(error)") }
        context.evaluateScript(script, withSourceURL: URL(string: "extension://\(id)/index.js"))
        if let error = takeException() { throw RuntimeError.loadFailed(error) }
        guard context.objectForKeyedSubscript("__echoExtension")?.isObject == true else {
            throw RuntimeError.notRegistered
        }
        let list = context.objectForKeyedSubscript("__echoExports")?.call(withArguments: [])?.toString() ?? "[]"
        exports = (try? JSONSerialization.jsonObject(with: Data(list.utf8)) as? [String]) ?? []
    }

    private func takeException() -> String? {
        defer { exception = nil }
        return exception
    }

    // MARK: Calling

    /// Calls a function the extension registered, with JSON-compatible arguments,
    /// and returns its JSON-compatible answer (nil for null).
    func call(_ name: String, _ arguments: [Any] = [], timeout: TimeInterval = 90) async throws -> Any? {
        guard !isStalled else { throw RuntimeError.stopped }
        let data = try JSONSerialization.data(withJSONObject: arguments, options: [.fragmentsAllowed])
        let argumentsJSON = String(decoding: data, as: UTF8.self)
        let once = ResumeOnce()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Any?, Error>) in
            once.set(continuation)
            queue.async {
                let result = Result { try self.callNow(name, argumentsJSON) }
                if case .failure(let error) = result { self.record("error", "\(name): \(error.localizedDescription)") }
                once.resume(with: result)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if once.resume(with: .failure(RuntimeError.timedOut)) {
                    self.isStalled = true
                    self.record("error", "\(name): timed out")
                }
            }
        }
    }

    private func callNow(_ name: String, _ argumentsJSON: String) throws -> Any? {
        guard let context, !isStalled else { throw RuntimeError.stopped }
        var answer = context.objectForKeyedSubscript("__echoCall")?.call(withArguments: [name, argumentsJSON])
        if let error = takeException() { throw RuntimeError.script(error) }
        var envelope = Self.object(answer)
        if envelope["missing"] as? Bool == true { throw RuntimeError.missingFunction(name) }
        var rounds = 0
        while envelope["pending"] as? Bool == true {
            rounds += 1
            guard rounds <= 2000, !isStalled else { throw RuntimeError.timedOut }
            answer = context.objectForKeyedSubscript("__echoSettle")?.call(withArguments: [])
            if let error = takeException() { throw RuntimeError.script(error) }
            envelope = Self.object(answer)
        }
        let value = envelope["value"]
        return value is NSNull ? nil : value
    }

    private static func object(_ value: JSValue?) -> [String: Any] {
        guard let text = value?.toString(),
              let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        else { return [:] }
        return object
    }

    // MARK: Host functions

    private func answer(_ name: String, _ argumentsJSON: String) -> String {
        let arguments = (try? JSONSerialization.jsonObject(with: Data(argumentsJSON.utf8), options: [.fragmentsAllowed])) as? [Any] ?? []
        func text(_ index: Int) -> String {
            guard index < arguments.count else { return "" }
            if let string = arguments[index] as? String { return string }
            if let number = arguments[index] as? NSNumber { return number.stringValue }
            return ""
        }
        let result: Any?
        switch name {
        case "log":
            record(text(0), text(1))
            result = nil
        case "http":
            result = request(arguments.first as? [String: Any] ?? [:])
        case "clearCookies":
            session.configuration.httpCookieStorage?.removeCookies(since: .distantPast)
            result = true
        case "storageGet":
            result = storage[text(0)]
        case "storageSet":
            storage[text(0)] = arguments.count > 1 ? arguments[1] : NSNull()
            saveStorage()
            result = true
        case "storageRemove":
            storage[text(0)] = nil
            saveStorage()
            result = true
        case "credentialGet":
            result = ExtensionSecrets.read(extension: id, key: "credential.\(text(0))")
        case "credentialSet":
            ExtensionSecrets.save(arguments.count > 1 ? arguments[1] : NSNull(), extension: id, key: "credential.\(text(0))")
            result = true
        case "credentialRemove":
            ExtensionSecrets.delete(extension: id, key: "credential.\(text(0))")
            result = true
        case "hash":
            result = Self.hash(text(0), Data(text(1).utf8))
        case "hmac":
            result = Self.hmac(text(0), key: Self.bytes(arguments.count > 1 ? arguments[1] : nil),
                               message: Self.bytes(arguments.count > 2 ? arguments[2] : nil))
        case "sleep":
            let milliseconds = min(max((arguments.first as? NSNumber)?.doubleValue ?? 0, 0), 10_000)
            Thread.sleep(forTimeInterval: milliseconds / 1000)
            result = true
        case "fileDownload":
            result = download(text(0), to: text(1), headers: arguments.count > 2 ? arguments[2] as? [String: Any] : nil)
        case "fileDownloadSegments":
            result = downloadSegments(arguments.count > 0 ? arguments[0] : nil,
                                      to: text(1), options: arguments.count > 2 ? arguments[2] as? [String: Any] : nil)
        case "ffmpegCopy":
            result = copyStream(text(0), to: text(1))
        case "fileExists":
            result = sandboxed(text(0)).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        case "fileSize":
            result = sandboxed(text(0)).flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? NSNumber } ?? 0
        case "fileDelete":
            result = sandboxed(text(0)).map { (try? FileManager.default.removeItem(at: $0)) != nil } ?? false
        default:
            record("warn", "Unknown host function \(name)")
            result = nil
        }
        guard let result, !(result is NSNull),
              let data = try? JSONSerialization.data(withJSONObject: result, options: [.fragmentsAllowed])
        else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }

    private func saveStorage() {
        guard manifest.permissions?.storage != false,
              let data = try? JSONSerialization.data(withJSONObject: storage) else { return }
        try? FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: storageURL, options: .atomic)
    }

    // MARK: Network

    private func request(_ options: [String: Any]) -> [String: Any] {
        let address = options["url"] as? String ?? ""
        guard let url = URL(string: address) else { return Self.failure(address, "Invalid URL") }
        guard Self.isAllowed(url, hosts: allowedHosts, allowHTTP: allowHTTP) else {
            record("warn", "Blocked request to \(url.host ?? address): not in the extension's permissions")
            return Self.failure(address, "Host not allowed by the extension's permissions: \(url.host ?? address)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = (options["method"] as? String ?? "GET").uppercased()
        for (key, value) in options["headers"] as? [String: Any] ?? [:] {
            if let text = SourceRepositoryParser.text(value) { request.setValue(text, forHTTPHeaderField: key) }
        }
        if let body = options["body"] as? String, request.httpMethod != "GET", request.httpMethod != "HEAD" {
            request.httpBody = Data(body.utf8)
        }
        let binary = options["binary"] as? Bool == true

        let (data, response, error) = perform(request)
        guard let http = response as? HTTPURLResponse else {
            return Self.failure(address, error?.localizedDescription ?? "No response")
        }
        let body = data ?? Data()
        guard body.count <= Self.maximumResponseSize else { return Self.failure(address, "Response too large") }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            let name = "\(key)", text = "\(value)"
            headers[name] = text
            headers[name.lowercased()] = text
        }
        var result: [String: Any] = [
            "ok": (200..<300).contains(http.statusCode),
            "status": http.statusCode,
            "statusText": HTTPURLResponse.localizedString(forStatusCode: http.statusCode),
            "body": String(data: body, encoding: .utf8) ?? String(decoding: body, as: UTF8.self),
            "headers": headers,
            "url": http.url?.absoluteString ?? address,
        ]
        if binary { result["bodyBase64"] = body.base64EncodedString() }
        return result
    }

    private func perform(_ request: URLRequest) -> (Data?, URLResponse?, Error?) {
        let semaphore = DispatchSemaphore(value: 0)
        let box = Box<(Data?, URLResponse?, Error?)>((nil, nil, nil))
        let task = session.dataTask(with: request) { data, response, error in
            box.value = (data, response, error)
            semaphore.signal()
        }
        task.resume()
        if semaphore.wait(timeout: .now() + 45) == .timedOut {
            task.cancel()
            return (nil, nil, URLError(.timedOut))
        }
        return box.value
    }

    private static func failure(_ url: String, _ message: String) -> [String: Any] {
        ["ok": false, "status": 0, "body": "", "headers": [String: String](), "url": url, "error": message]
    }

    /// "*", "host.com", "*.host.com" (subdomains and host.com itself); a scheme or path is ignored.
    static func hostPattern(_ entry: String) -> String? {
        var text = entry.trimmingCharacters(in: .whitespaces).lowercased()
        if let range = text.range(of: "://") { text = String(text[range.upperBound...]) }
        text = String(text.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
        if text != "*", let colon = text.lastIndex(of: ":"), !text.contains("]") { text = String(text[..<colon]) }
        return text.isEmpty ? nil : text
    }

    static func isAllowed(_ url: URL, hosts: [String], allowHTTP: Bool) -> Bool {
        guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(), !host.isEmpty else { return false }
        guard scheme == "https" || (scheme == "http" && allowHTTP) else { return false }
        return hosts.contains { pattern in
            if pattern == "*" || pattern == host { return true }
            if pattern.hasPrefix("*.") {
                let base = String(pattern.dropFirst(2))
                return host == base || host.hasSuffix("." + base)
            }
            return false
        }
    }

    // MARK: Files

    /// A path inside the extension's own folder; anything else is refused.
    private func sandboxed(_ path: String) -> URL? {
        guard allowsFiles, !path.isEmpty else { return nil }
        let root = filesURL.standardizedFileURL
        let relative = path.hasPrefix("/") ? (path as NSString).lastPathComponent : path
        let url = root.appendingPathComponent(relative).standardizedFileURL
        guard url.path.hasPrefix(root.path + "/") else { return nil }
        return url
    }

    private func download(_ address: String, to path: String, headers: [String: Any]?) -> [String: Any] {
        guard allowsFiles else { return ["success": false, "error": "Downloading is not allowed for this extension in Echo"] }
        guard let url = URL(string: address), Self.isAllowed(url, hosts: allowedHosts, allowHTTP: allowHTTP) else {
            return ["success": false, "error": "Host not allowed by the extension's permissions"]
        }
        guard let destination = sandboxed(path) else { return ["success": false, "error": "Path outside the extension's folder"] }
        var request = URLRequest(url: url)
        for (key, value) in headers ?? [:] {
            if let text = SourceRepositoryParser.text(value) { request.setValue(text, forHTTPHeaderField: key) }
        }
        let semaphore = DispatchSemaphore(value: 0)
        let box = Box<(URL?, URLResponse?, Error?)>((nil, nil, nil))
        let task = session.downloadTask(with: request) { location, response, error in
            // The temporary file is gone once this returns: move it now.
            if let location {
                let kept = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try? FileManager.default.moveItem(at: location, to: kept)
                box.value = (kept, response, error)
            } else {
                box.value = (nil, response, error)
            }
            semaphore.signal()
        }
        task.resume()
        guard semaphore.wait(timeout: .now() + 600) == .success else {
            task.cancel()
            return ["success": false, "error": "Timed out"]
        }
        let (location, response, error) = box.value
        guard let location, let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return ["success": false, "error": error?.localizedDescription ?? "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"]
        }
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            return ["success": false, "error": error.localizedDescription]
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.intValue ?? 0
        return ["success": true, "path": destination.path, "size": size]
    }

    /// Downloads an ordered list of ordinary, permitted media segments and joins
    /// their bytes into one sandboxed file. Each segment URL and redirect is
    /// checked against the extension's declared network permissions.
    private func downloadSegments(_ raw: Any?, to path: String, options: [String: Any]?) -> [String: Any] {
        guard allowsFiles else { return ["success": false, "error": "Downloading is not allowed for this extension in Echo"] }
        guard let specs = raw as? [[String: Any]], !specs.isEmpty, specs.count <= 20_000 else {
            return ["success": false, "error": "Segments must be a non-empty array with at most 20000 entries"]
        }
        guard let destination = sandboxed(path) else {
            return ["success": false, "error": "Path outside the extension's folder"]
        }
        let commonHeaders = options?["headers"] as? [String: Any] ?? [:]
        let maxBytes = min(max((options?["maxBytes"] as? NSNumber)?.int64Value ?? 2_000_000_000, 1), 2_000_000_000)
        var output = Data()
        output.reserveCapacity(min(Int(maxBytes), 16 * 1024 * 1024))
        for (index, spec) in specs.enumerated() {
            guard let address = spec["url"] as? String, let url = URL(string: address),
                  Self.isAllowed(url, hosts: allowedHosts, allowHTTP: allowHTTP) else {
                return ["success": false, "error": "Segment \(index) host is not allowed by the extension's permissions"]
            }
            var request = URLRequest(url: url)
            for (key, value) in commonHeaders.merging(spec["headers"] as? [String: Any] ?? [:], uniquingKeysWith: { _, new in new }) {
                if let value = SourceRepositoryParser.text(value) { request.setValue(value, forHTTPHeaderField: key) }
            }
            let (data, response, error) = perform(request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), let data else {
                return ["success": false, "error": "Segment \(index) failed: \(error?.localizedDescription ?? "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")"]
            }
            guard Int64(output.count) + Int64(data.count) <= maxBytes else {
                return ["success": false, "error": "Segmented download exceeds the configured size limit"]
            }
            output.append(data)
        }
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try output.write(to: destination, options: .atomic)
            return ["success": true, "path": destination.path, "size": output.count, "segments": specs.count, "attempts": specs.count]
        } catch {
            return ["success": false, "error": error.localizedDescription]
        }
    }

    /// `ffmpeg.convert(input, output, {codec: "copy"})`: joined segments are already a
    /// complete file, so the copy moves it into place inside the extension's folder.
    private func copyStream(_ input: String, to output: String) -> [String: Any] {
        guard let source = sandboxed(input), let destination = sandboxed(output) else {
            return ["success": false, "error": "Path outside the extension's folder"]
        }
        guard FileManager.default.fileExists(atPath: source.path) else {
            return ["success": false, "error": "Input file not found"]
        }
        do {
            if source != destination {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: source, to: destination)
            }
            return ["success": true, "path": destination.path]
        } catch {
            return ["success": false, "error": error.localizedDescription]
        }
    }

    // MARK: Crypto

    static func hash(_ algorithm: String, _ data: Data) -> String {
        func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
            digest.map { String(format: "%02x", $0) }.joined()
        }
        switch algorithm.lowercased() {
        case "md5": return hex(Insecure.MD5.hash(data: data))
        case "sha1": return hex(Insecure.SHA1.hash(data: data))
        case "sha512": return hex(SHA512.hash(data: data))
        default: return hex(SHA256.hash(data: data))
        }
    }

    static func hmac(_ algorithm: String, key: Data, message: Data) -> [Int] {
        let symmetric = SymmetricKey(data: key)
        switch algorithm.lowercased() {
        case "sha1": return HMAC<Insecure.SHA1>.authenticationCode(for: message, using: symmetric).map { Int($0) }
        case "sha512": return HMAC<SHA512>.authenticationCode(for: message, using: symmetric).map { Int($0) }
        default: return HMAC<SHA256>.authenticationCode(for: message, using: symmetric).map { Int($0) }
        }
    }

    private static func bytes(_ value: Any?) -> Data {
        if let list = value as? [Any] {
            return Data(list.map { UInt8(truncatingIfNeeded: ($0 as? NSNumber)?.intValue ?? 0) })
        }
        if let text = value as? String { return Data(text.utf8) }
        return Data()
    }
}

// MARK: - Helpers

/// Follows a redirect only to a host the extension may reach.
private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    let allows: (URL) -> Bool
    init(_ allows: @escaping (URL) -> Bool) { self.allows = allows }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(allows) == true ? request : nil)
    }
}

private final class Box<Value>: @unchecked Sendable {
    var value: Value
    init(_ value: Value) { self.value = value }
}

/// Resumes a continuation once, from whichever finishes first: the call or its time limit.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Any?, Error>?

    func set(_ continuation: CheckedContinuation<Any?, Error>) {
        lock.lock(); defer { lock.unlock() }
        self.continuation = continuation
    }

    @discardableResult
    func resume(with result: Result<Any?, Error>) -> Bool {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        guard let continuation else { return false }
        continuation.resume(with: result)
        return true
    }
}

/// An extension's secrets (credentials and secret settings) in the Keychain.
enum ExtensionSecrets {
    static func account(_ id: String, _ key: String) -> String { "echo.ext.\(id).\(key)" }

    static func save(_ value: Any, extension id: String, key: String) {
        guard !(value is NSNull),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
        else { delete(extension: id, key: key); return }
        KeychainHelper.save(String(decoding: data, as: UTF8.self), for: account(id, key))
        var keys = UserDefaults.standard.stringArray(forKey: indexKey(id)) ?? []
        if !keys.contains(key) { keys.append(key); UserDefaults.standard.set(keys, forKey: indexKey(id)) }
    }

    /// Removes every secret of an extension, when it is uninstalled.
    static func deleteAll(extension id: String) {
        for key in UserDefaults.standard.stringArray(forKey: indexKey(id)) ?? [] {
            KeychainHelper.delete(account(id, key))
        }
        UserDefaults.standard.removeObject(forKey: indexKey(id))
    }

    private static func indexKey(_ id: String) -> String { "echo.ext.secretKeys.\(id)" }

    static func read(extension id: String, key: String) -> Any? {
        guard let text = KeychainHelper.read(account(id, key)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])) ?? text
    }

    static func delete(extension id: String, key: String) {
        KeychainHelper.delete(account(id, key))
    }
}
