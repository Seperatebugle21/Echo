import Foundation
import Observation
import UserNotifications

// ============================================================
// MARK: - Echo Online
// ============================================================
//
// The account and everything around friends: what they play, shared
// playlists (linked to playlists in the library), live listening rooms,
// the leaderboard, stats and daily discovery. Talks to Supabase over
// its REST API (Documentation/EchoOnline.sql).

@MainActor @Observable
final class EchoOnline {
    static let shared = EchoOnline()

    private(set) var session: OnlineSession?
    private(set) var me: OnlineProfile?
    private(set) var friends: [OnlineFriend] = []
    private(set) var requests: [OnlineFriendRequest] = []
    private(set) var sharedPlaylists: [OnlineSharedPlaylist] = []
    private(set) var liveRooms: [OnlineLiveRoom] = []
    private(set) var leaderboard: [OnlineLeaderboardEntry] = []
    private(set) var discovery: [OnlineDiscovery] = []
    private(set) var inbox: [OnlineInboxItem] = []
    /// Set by a tapped inbox notification; the hub opens the inbox.
    var openInbox = false
    private(set) var isLoading = false
    var lastError: String?

    /// The room this Echo is in, and the state it last saw.
    private(set) var room: OnlineRoomState?
    private(set) var roomMissingTrack: OnlineTrack?
    /// Server clock minus this device's clock, so rooms stay in sync.
    private var clockOffset: TimeInterval = 0

    var isSignedIn: Bool { session != nil }
    var isHost: Bool { room != nil && room?.host == session?.userID }
    var incomingRequests: [OnlineFriendRequest] { requests.filter(\.incoming) }
    var unseenInbox: Int { inbox.filter { !$0.seen }.count }
    /// Friend requests and unseen inbox items, for the badge on Home.
    var badgeCount: Int { incomingRequests.count + unseenInbox }

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var roomLoop: Task<Void, Never>?
    @ObservationIgnored private var lastActivity: (key: String, playing: Bool, at: Date)?
    @ObservationIgnored private var listen: (songID: UUID, played: Double, logged: Bool)?
    @ObservationIgnored private var lastSync = Date.distantPast
    @ObservationIgnored private var syncing = false
    @ObservationIgnored private var lastHostPush = Date.distantPast

    private init() {
        session = OnlineKeychain.load()
        if session != nil { start() }
    }

    // MARK: Account

    func signUp(email: String, password: String, username: String) async throws -> Bool {
        let name = username.lowercased().trimmingCharacters(in: .whitespaces)
        let available: Bool = try await rpc("echo_username_available", ["name": name], signedIn: false)
        guard available else { throw OnlineError.server(EchoLocalization.string("online_username_taken")) }
        let data = try await send("/auth/v1/signup?redirect_to=echo%3A%2F%2Fauth-callback", method: "POST", body: [
            "email": email.trimmingCharacters(in: .whitespaces), "password": password,
            "data": ["username": name, "display_name": username.trimmingCharacters(in: .whitespaces)],
        ], signedIn: false)
        // With "Confirm email" on, Supabase sends a mail first and returns no session.
        guard let signedIn = try? sessionFrom(data) else { return false }
        apply(signedIn)
        return true
    }

    func signIn(email: String, password: String) async throws {
        let data = try await send("/auth/v1/token?grant_type=password", method: "POST",
                                  body: ["email": email.trimmingCharacters(in: .whitespaces), "password": password], signedIn: false)
        apply(try sessionFrom(data))
    }

    // MARK: Phone, Google and Apple

    /// Where Supabase sends the browser back to after Google or Apple. Add it under
    /// Authentication → URL Configuration → Redirect URLs.
    static let authCallback = "echo://auth-callback"

    /// The page that signs in with Google or Apple; open it with a web authentication session.
    func authorizeURL(_ provider: OnlineProvider) throws -> URL {
        guard EchoOnlineConfig.isConfigured, var parts = URLComponents(string: EchoOnlineConfig.url + "/auth/v1/authorize") else {
            throw OnlineError.notConfigured
        }
        parts.queryItems = [
            URLQueryItem(name: "provider", value: provider.rawValue),
            URLQueryItem(name: "redirect_to", value: Self.authCallback),
        ]
        guard let url = parts.url else { throw OnlineError.notConfigured }
        return url
    }

    /// Finishes a Google or Apple sign-in from the address the browser came back to.
    func finishSignIn(callback: URL) throws {
        var values: [String: String] = [:]
        for text in [callback.query, callback.fragment].compactMap({ $0 }) {
            for pair in text.split(separator: "&") {
                let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                values[parts[0]] = parts[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? parts[1]
            }
        }
        if let problem = values["error_description"] ?? values["error"] { throw OnlineError.server(problem) }
        guard let access = values["access_token"], let refresh = values["refresh_token"] else { throw OnlineError.signedOut }
        apply(try sessionFrom(access: access, refresh: refresh, expires: Double(values["expires_in"] ?? "") ?? 3600))
    }

    /// Texts a sign-in code to a phone number (international form, +32…).
    func sendCode(phone: String) async throws {
        try await send("/auth/v1/otp", method: "POST", body: ["phone": Self.phone(phone)], signedIn: false)
    }

    func verify(phone: String, code: String) async throws {
        let data = try await send("/auth/v1/verify", method: "POST", body: [
            "phone": Self.phone(phone), "token": code.filter(\.isNumber), "type": "sms",
        ], signedIn: false)
        apply(try sessionFrom(data))
    }

    static func phone(_ text: String) -> String {
        let digits = text.filter(\.isNumber)
        if text.trimmingCharacters(in: .whitespaces).hasPrefix("+") { return "+" + digits }
        if digits.hasPrefix("00") { return "+" + digits.dropFirst(2) }
        return "+" + digits
    }

    /// Accounts made with a phone, Google or Apple start with a generated username.
    var needsUsername: Bool {
        guard let me else { return false }
        return me.username.range(of: "^user[0-9a-f]{8,16}$", options: .regularExpression) != nil
    }

    func setUsername(_ username: String) async throws {
        guard let id = session?.userID else { throw OnlineError.signedOut }
        let name = username.lowercased().trimmingCharacters(in: .whitespaces)
        let available: Bool = try await rpc("echo_username_available", ["name": name])
        guard available else { throw OnlineError.server(EchoLocalization.string("online_username_taken")) }
        var patch: [String: Any] = ["username": name]
        if me?.displayName.isEmpty ?? true { patch["display_name"] = username.trimmingCharacters(in: .whitespaces) }
        let data = try await send("profiles?id=eq.\(id.uuidString.lowercased())".restPath, method: "PATCH", body: patch, prefer: "return=representation")
        me = (try? OnlineJSON.decoder.decode([OnlineProfile].self, from: data))?.first ?? me
    }

    func signOut() {
        let token = session?.accessToken
        stop()
        leaveRoomLocally()
        session = nil
        me = nil
        friends = []; requests = []; sharedPlaylists = []; liveRooms = []; leaderboard = []; discovery = []; inbox = []
        OnlineKeychain.save(nil)
        if let token { Task { _ = try? await self.raw("/auth/v1/logout", method: "POST", body: nil, token: token) } }
    }

    private func apply(_ session: OnlineSession) {
        self.session = session
        OnlineKeychain.save(session)
        start()
        // Background checks of the inbox ride along with the podcast refresh.
        PodcastNotifications.shared.schedule()
    }

    private func sessionFrom(_ data: Data) throws -> OnlineSession {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = json["access_token"] as? String, let refresh = json["refresh_token"] as? String,
              let user = json["user"] as? [String: Any], let idText = user["id"] as? String, let id = UUID(uuidString: idText) else {
            throw OnlineError.signedOut
        }
        let expires = (json["expires_in"] as? Double) ?? 3600
        return OnlineSession(accessToken: access, refreshToken: refresh, expiresAt: Date().addingTimeInterval(expires - 30),
                             userID: id, email: Self.contact(email: user["email"] as? String, phone: user["phone"] as? String))
    }

    /// A session from bare tokens: who it is comes from the token itself.
    private func sessionFrom(access: String, refresh: String, expires: Double) throws -> OnlineSession {
        let parts = access.split(separator: ".")
        guard parts.count >= 2 else { throw OnlineError.signedOut }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sub = claims["sub"] as? String, let id = UUID(uuidString: sub) else { throw OnlineError.signedOut }
        return OnlineSession(accessToken: access, refreshToken: refresh, expiresAt: Date().addingTimeInterval(expires - 30),
                             userID: id, email: Self.contact(email: claims["email"] as? String, phone: claims["phone"] as? String))
    }

    private static func contact(email: String?, phone: String?) -> String {
        if let email, !email.isEmpty { return email }
        if let phone, !phone.isEmpty { return "+" + phone.filter(\.isNumber) }
        return ""
    }

    private func refreshSession() async throws {
        guard let current = session else { throw OnlineError.signedOut }
        let data = try await send("/auth/v1/token?grant_type=refresh_token", method: "POST",
                                  body: ["refresh_token": current.refreshToken], signedIn: false)
        let fresh = try sessionFrom(data)
        session = fresh
        OnlineKeychain.save(fresh)
    }

    // MARK: Requests

    private func raw(_ path: String, method: String, body: Any?, token: String?, prefer: String? = nil) async throws -> (Data, Int) {
        guard EchoOnlineConfig.isConfigured, let url = URL(string: EchoOnlineConfig.url + path) else { throw OnlineError.notConfigured }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue(EchoOnlineConfig.key, forHTTPHeaderField: "apikey")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let prefer { request.setValue(prefer, forHTTPHeaderField: "Prefer") }
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if let date = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Date"),
           let server = Self.httpDate.date(from: date) {
            clockOffset = server.timeIntervalSinceNow
        }
        return (data, status)
    }

    nonisolated(unsafe) private static let httpDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f
    }()

    @discardableResult
    private func send(_ path: String, method: String = "GET", body: Any? = nil, signedIn: Bool = true, prefer: String? = nil) async throws -> Data {
        if signedIn {
            guard let current = session else { throw OnlineError.signedOut }
            if current.expiresAt < Date() { try await refreshSession() }
        }
        var (data, status) = try await raw(path, method: method, body: body, token: signedIn ? session?.accessToken : nil, prefer: prefer)
        if status == 401, signedIn {
            do { try await refreshSession() } catch { signOut(); throw OnlineError.signedOut }
            (data, status) = try await raw(path, method: method, body: body, token: session?.accessToken, prefer: prefer)
        }
        guard (200..<300).contains(status) else { throw OnlineError.server(Self.message(data, status: status)) }
        return data
    }

    private static func message(_ data: Data, status: Int) -> String {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let text = (json?["msg"] ?? json?["message"] ?? json?["error_description"] ?? json?["error"]) as? String
        if let text, text.localizedCaseInsensitiveContains("invalid login") { return EchoLocalization.string("online_error_login") }
        if let text, text.localizedCaseInsensitiveContains("already registered") { return EchoLocalization.string("online_error_email_used") }
        if let text, text.localizedCaseInsensitiveContains("could not find the function") || text.localizedCaseInsensitiveContains("does not exist") {
            return EchoLocalization.string("online_error_schema")
        }
        return text ?? "HTTP \(status)"
    }

    private func rpc<T: Decodable>(_ name: String, _ params: [String: Any] = [:], signedIn: Bool = true) async throws -> T {
        let data = try await send("/rest/v1/rpc/\(name)", method: "POST", body: params, signedIn: signedIn)
        return try OnlineJSON.decoder.decode(T.self, from: data)
    }

    private func rpcVoid(_ name: String, _ params: [String: Any] = [:]) async throws {
        try await send("/rest/v1/rpc/\(name)", method: "POST", body: params)
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        try OnlineJSON.decoder.decode(T.self, from: try await send("/rest/v1/\(path)"))
    }

    // MARK: Loading

    func refresh() async {
        guard isSignedIn else { return }
        isLoading = true
        defer { isLoading = false }
        guard let id = session?.userID else { return }
        // Every part loads on its own: one that fails no longer leaves the others empty.
        var problems: [String] = []
        func note(_ error: Error, _ part: String) {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            problems.append("\(part): \(Self.describe(error))")
        }
        do {
            let profiles: [OnlineProfile] = try await get("profiles?id=eq.\(id.uuidString.lowercased())&select=*")
            if let mine = profiles.first { me = mine }
        } catch { note(error, "profile") }
        do { friends = try await rpc("echo_friends") } catch { note(error, "friends") }
        do { requests = try await rpc("echo_friend_requests") } catch { note(error, "requests") }
        do { sharedPlaylists = try await rpc("echo_shared_playlists") } catch { note(error, "playlists") }
        do { liveRooms = try await rpc("echo_live_rooms") } catch { note(error, "rooms") }
        lastError = problems.isEmpty ? nil : problems.joined(separator: "\n")
        await loadInbox()
        await syncPlaylists()
    }

    /// Friends, requests and rooms without the full refresh (the background loop).
    private func refreshFriends() async {
        if let list: [OnlineFriend] = try? await rpc("echo_friends") { friends = list }
        if let list: [OnlineFriendRequest] = try? await rpc("echo_friend_requests") { requests = list }
    }

    /// A readable reason, with the field when the server's answer could not be read.
    static func describe(_ error: Error) -> String {
        guard let decoding = error as? DecodingError else { return error.localizedDescription }
        func path(_ context: DecodingError.Context) -> String {
            context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        }
        switch decoding {
        case .keyNotFound(let key, let context): return "missing \(path(context)).\(key.stringValue)"
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
            return "\(path(context)): \(context.debugDescription)"
        @unknown default: return error.localizedDescription
        }
    }

    func loadLeaderboard(days: Int) async {
        do { leaderboard = try await rpc("echo_leaderboard", ["days": days]) } catch { lastError = error.localizedDescription }
    }

    func loadDiscovery() async {
        do {
            let all: [OnlineDiscovery] = try await rpc("echo_daily_discovery", ["max_count": 60])
            let library = Set(MusicLibraryManager.shared.songs.map(\.onlineKey))
            discovery = all.filter { !library.contains($0.track.key) }
        } catch { lastError = error.localizedDescription }
    }

    func stats(for person: UUID, days: Int) async -> OnlineStats? {
        try? await rpc("echo_stats", ["person": person.uuidString.lowercased(), "days": days])
    }

    // MARK: Friends

    func search(_ query: String) async -> [OnlineUserResult] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        return (try? await rpc("echo_search_users", ["q": q])) ?? []
    }

    func addFriend(_ id: UUID) async -> String? {
        let status: String? = try? await rpc("echo_request_friend", ["other": id.uuidString.lowercased()])
        await refresh()
        return status
    }

    func respond(to id: UUID, accept: Bool) async {
        try? await rpcVoid("echo_respond_friend", ["other": id.uuidString.lowercased(), "accept": accept])
        await refresh()
    }

    func removeFriend(_ id: UUID) async { await respond(to: id, accept: false) }

    // MARK: Profile

    func updateProfile(displayName: String? = nil, bio: String? = nil, color: Int? = nil, shareActivity: Bool? = nil, pinned: [OnlineTrack]? = nil) async {
        guard let id = session?.userID else { return }
        var patch: [String: Any] = [:]
        if let displayName { patch["display_name"] = String(displayName.prefix(40)) }
        if let bio { patch["bio"] = String(bio.prefix(160)) }
        if let color { patch["avatar_color"] = color }
        if let shareActivity { patch["share_activity"] = shareActivity }
        if let pinned { patch["pinned"] = pinned.prefix(5).map(\.json) }
        do {
            let data = try await send("profiles?id=eq.\(id.uuidString.lowercased())".restPath, method: "PATCH", body: patch, prefer: "return=representation")
            me = (try? OnlineJSON.decoder.decode([OnlineProfile].self, from: data))?.first ?? me
        } catch { lastError = error.localizedDescription }
    }

    func pin(_ song: Song) async {
        var pinned = me?.pinned ?? []
        let track = OnlineTrack(song)
        pinned.removeAll { $0.key == track.key }
        pinned.insert(track, at: 0)
        await updateProfile(pinned: Array(pinned.prefix(5)))
    }

    func unpin(_ track: OnlineTrack) async {
        await updateProfile(pinned: (me?.pinned ?? []).filter { $0.key != track.key })
    }

    // MARK: Background work: activity, listens, playlists

    private func start() {
        askForNotifications()
        loop?.cancel()
        loop = Task { [weak self] in
            await self?.refresh()
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard let self, self.isSignedIn else { return }
                await self.reportPlayback()
                tick += 1
                if tick % 6 == 0 { try? await self.rpcVoid("echo_heartbeat") }
                if Date().timeIntervalSince(self.lastSync) > 90 || self.linkedPlaylistsChanged() { await self.syncPlaylists() }
                if tick % 9 == 0, let rooms: [OnlineLiveRoom] = try? await self.rpc("echo_live_rooms") { self.liveRooms = rooms }
                if tick % 3 == 0 { await self.loadInbox() }
                if tick % 3 == 1 { await self.refreshFriends() }
            }
        }
    }

    private func stop() {
        loop?.cancel(); loop = nil
        roomLoop?.cancel(); roomLoop = nil
    }

    /// What is playing goes to friends; every song heard for 30 seconds counts as a listen.
    private func reportPlayback() async {
        let player = AudioPlayerManager.shared
        let song = player.currentSong.flatMap { $0.podcastEpisodeID == nil ? $0 : nil }
        let playing = player.isPlaying && song != nil

        if let song {
            if listen?.songID != song.id { listen = (song.id, 0, false) }
            if playing { listen?.played += 10 }
            if let current = listen, !current.logged, current.played >= min(30, max(10, player.duration * 0.5)) {
                listen?.logged = true
                let body: [String: Any?] = ["title": song.title, "artist": song.artist, "album": song.album, "genre": song.genre,
                                            "seconds": Int(player.duration.isFinite ? min(max(player.duration, 0), 1200) : 0)]
                try? await send("/rest/v1/listens", method: "POST", body: body.compactMapValues { $0 }, prefer: "return=minimal")
            }
        }

        let key = song.map { OnlineTrack($0).key } ?? ""
        let changed = lastActivity.map { $0.key != key || $0.playing != playing || Date().timeIntervalSince($0.at) > 240 } ?? true
        guard changed, let id = session?.userID else { return }
        lastActivity = (key, playing, Date())
        var body: [String: Any] = ["user_id": id.uuidString.lowercased(), "playing": playing, "updated_at": OnlineJSON.string(Date())]
        body["track"] = song.map { OnlineTrack($0, duration: player.duration).json } ?? NSNull()
        try? await send("/rest/v1/activity?on_conflict=user_id", method: "POST", body: body, prefer: "resolution=merge-duplicates,return=minimal")
    }

    // MARK: Inbox

    func loadInbox() async {
        guard let items: [OnlineInboxItem] = try? await rpc("echo_inbox") else { return }
        inbox = items
        await notify(items)
    }

    /// Checks the inbox when iOS wakes Echo in the background.
    func backgroundCheck() async {
        guard isSignedIn else { return }
        await loadInbox()
    }

    /// Highest inbox id a notification went out for, so each item is announced once.
    private var notifiedInbox: Int? {
        get { UserDefaults.standard.object(forKey: "echoOnline.inboxNotified.\(session?.userID.uuidString ?? "")") as? Int }
        set { UserDefaults.standard.set(newValue, forKey: "echoOnline.inboxNotified.\(session?.userID.uuidString ?? "")") }
    }

    private func notify(_ items: [OnlineInboxItem]) async {
        let newest = items.map(\.id).max() ?? 0
        // The first look after signing in only sets where "new" starts (also with an empty inbox,
        // or the very first item would never be announced).
        guard let baseline = notifiedInbox else { notifiedInbox = newest; return }
        if newest > baseline { notifiedInbox = newest }
        let fresh = items.filter { !$0.seen && $0.id > baseline }.sorted { $0.id < $1.id }
        guard !fresh.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else { return }
        for item in fresh.suffix(5) {
            let content = UNMutableNotificationContent()
            content.title = OL("online_notification_title", item.senderName)
            var body = item.title
            if let subtitle = item.subtitle, !subtitle.isEmpty { body += " · " + subtitle }
            if item.tracks.count > 1 { body += " · " + OL("online_notification_songs", item.tracks.count) }
            if let message = item.message, !message.isEmpty { body += "\n“" + message + "”" }
            content.body = body
            content.sound = .default
            content.threadIdentifier = "echo-online-inbox"
            content.userInfo = ["echoOnlineInbox": item.id]
            try? await center.add(UNNotificationRequest(identifier: "echo-online-inbox-\(item.id)", content: content, trigger: nil))
        }
    }

    /// Asks once for permission to show notifications for the inbox.
    private func askForNotifications() {
        Task {
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
    }

    /// Sends songs to friends' inboxes. Returns false when nothing could be sent.
    func deliver(_ subject: EchoShareSubject, to friends: [UUID], message: String) async -> Bool {
        let songs = subject.songs.prefix(500)
        guard !friends.isEmpty, !songs.isEmpty else { return false }
        let kind: String = switch subject {
        case .playlist: "playlist"
        case .song: "song"
        case .album: "album"
        case .artist: "artist"
        }
        let tracks = songs.map { OnlineTrack($0).json }
        let note = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = friends.map { friend -> [String: Any] in
            var row: [String: Any] = ["recipient": friend.uuidString.lowercased(), "kind": kind,
                                      "title": String(subject.name.prefix(200)), "tracks": tracks]
            if let subtitle = subject.subtitle { row["subtitle"] = subtitle }
            if !note.isEmpty { row["message"] = String(note.prefix(300)) }
            return row
        }
        do {
            try await send("/rest/v1/inbox", method: "POST", body: rows, prefer: "return=minimal")
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func markSeen(_ item: OnlineInboxItem) async {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["echo-online-inbox-\(item.id)"])
        guard !item.seen else { return }
        if let i = inbox.firstIndex(where: { $0.id == item.id }) { inbox[i].seen = true }
        try? await send("/rest/v1/inbox?id=eq.\(item.id)", method: "PATCH", body: ["seen": true], prefer: "return=minimal")
    }

    func delete(_ item: OnlineInboxItem) async {
        inbox.removeAll { $0.id == item.id }
        try? await send("/rest/v1/inbox?id=eq.\(item.id)", method: "DELETE", prefer: "return=minimal")
    }

    /// Keeps a sent playlist: a new playlist with the songs already here, the rest downloaded into it.
    func saveAsPlaylist(_ item: OnlineInboxItem, ask: ((MornyeDownloadRequest) -> Void)?) {
        let library = MusicLibraryManager.shared
        var playlist = library.createPlaylist(name: item.title)
        playlist.songIDs = item.tracks.compactMap { localSong(for: $0)?.id }
        if let i = library.playlists.firstIndex(where: { $0.id == playlist.id }) { library.playlists[i] = playlist }
        let missing = item.tracks.filter { localSong(for: $0) == nil }
        if !missing.isEmpty { download(missing, title: item.title, playlistID: playlist.id, ask: ask) }
    }

    // MARK: Shared playlists

    /// The songs each linked playlist had at the last sync, to tell additions and removals apart.
    private var syncedSongs: [String: [String]] {
        get { (UserDefaults.standard.dictionary(forKey: "echoOnline.syncedSongs") as? [String: [String]]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "echoOnline.syncedSongs") }
    }

    private func linkedPlaylistsChanged() -> Bool {
        let synced = syncedSongs
        return MusicLibraryManager.shared.playlists.contains { playlist in
            guard let online = playlist.onlineID else { return false }
            return synced[online.uuidString] != playlist.songIDs.map(\.uuidString)
        }
    }

    func syncPlaylists() async {
        guard isSignedIn, !syncing else { return }
        syncing = true
        defer { syncing = false; lastSync = Date() }
        let library = MusicLibraryManager.shared
        var synced = syncedSongs
        var index: [String: Song] = [:]
        for song in library.songs where song.podcastEpisodeID == nil { index[song.onlineKey] = index[song.onlineKey] ?? song }

        for shared in sharedPlaylists {
            let key = shared.id.uuidString
            // A linked playlist deleted from the library: leave it (the owner deletes it).
            if synced[key] != nil, !library.playlists.contains(where: { $0.onlineID == shared.id }) {
                synced[key] = nil
                syncedSongs = synced
                await leave(shared)
                continue
            }
            guard let rows: [OnlineSharedTrack] = try? await get("shared_playlist_tracks?playlist_id=eq.\(key.lowercased())&select=*&order=position.asc") else { continue }
            let localIndex = library.playlists.firstIndex { $0.onlineID == shared.id }
            if let localIndex {
                // Songs added or removed here since the last sync go up first.
                let local = library.playlists[localIndex].songIDs
                let before = Set(synced[key] ?? [])
                let added = local.filter { !before.contains($0.uuidString) }.compactMap(library.song(withID:))
                let removed = before.subtracting(local.map(\.uuidString)).compactMap { UUID(uuidString: $0) }.compactMap(library.song(withID:))
                let serverKeys = Set(rows.map(\.track.key))
                let fresh = added.filter { !serverKeys.contains($0.onlineKey) }
                if !fresh.isEmpty {
                    let start = (rows.last?.position ?? Date().timeIntervalSince1970) + 1
                    let body = fresh.enumerated().map { offset, song -> [String: Any] in
                        var row: [String: Any] = ["playlist_id": key.lowercased(), "title": song.title, "artist": song.artist, "position": start + Double(offset)]
                        row["album"] = song.album.map { $0 as Any } ?? NSNull()
                        return row
                    }
                    try? await send("/rest/v1/shared_playlist_tracks", method: "POST", body: body, prefer: "return=minimal")
                }
                let removedKeys = Set(removed.map(\.onlineKey))
                let doomed = rows.filter { removedKeys.contains($0.track.key) }.map { $0.id.uuidString.lowercased() }
                if !doomed.isEmpty {
                    try? await send("/rest/v1/shared_playlist_tracks?id=in.(\(doomed.joined(separator: ",")))", method: "DELETE", prefer: "return=minimal")
                }
            }
            // Then the server's list becomes the playlist, with the songs this library has.
            guard let latest: [OnlineSharedTrack] = try? await get("shared_playlist_tracks?playlist_id=eq.\(key.lowercased())&select=*&order=position.asc") else { continue }
            var seen = Set<UUID>()
            let songIDs = latest.compactMap { index[$0.track.key]?.id }.filter { seen.insert($0).inserted }
            if let i = library.playlists.firstIndex(where: { $0.onlineID == shared.id }) {
                if library.playlists[i].songIDs != songIDs { library.playlists[i].songIDs = songIDs }
                if library.playlists[i].name != shared.name { library.playlists[i].name = shared.name }
            } else {
                var playlist = library.createPlaylist(name: shared.name)
                playlist.songIDs = songIDs
                playlist.onlineID = shared.id
                if let i = library.playlists.firstIndex(where: { $0.id == playlist.id }) { library.playlists[i] = playlist }
            }
            synced[key] = songIDs.map(\.uuidString)
        }
        // A playlist that is no longer shared with this account stays as an ordinary playlist.
        let current = Set(sharedPlaylists.map(\.id))
        for i in library.playlists.indices {
            if let online = library.playlists[i].onlineID, !current.contains(online), sharedPlaylistsLoaded {
                library.playlists[i].onlineID = nil
                synced[online.uuidString] = nil
            }
        }
        syncedSongs = synced
    }

    /// Set once the list came from the server, so an empty list is real.
    private var sharedPlaylistsLoaded: Bool { lastError == nil }

    func tracks(of playlist: UUID) async -> [OnlineSharedTrack] {
        (try? await get("shared_playlist_tracks?playlist_id=eq.\(playlist.uuidString.lowercased())&select=*&order=position.asc")) ?? []
    }

    /// Shares a playlist with friends: the playlist itself, or a copy of it.
    @discardableResult
    func share(_ playlist: Playlist, asCopy: Bool) async -> OnlineSharedPlaylist? {
        let library = MusicLibraryManager.shared
        let songs = library.songs(in: playlist).filter { $0.podcastEpisodeID == nil }
        do {
            let data = try await send("/rest/v1/shared_playlists", method: "POST", body: ["name": playlist.displayName()], prefer: "return=representation")
            guard let row = (try JSONSerialization.jsonObject(with: data) as? [[String: Any]])?.first,
                  let idText = row["id"] as? String, let id = UUID(uuidString: idText) else { return nil }
            if !songs.isEmpty {
                let base = Date().timeIntervalSince1970
                let body = songs.enumerated().map { offset, song -> [String: Any] in
                    var value: [String: Any] = ["playlist_id": idText, "title": song.title, "artist": song.artist, "position": base + Double(offset)]
                    // Every row needs the same keys ("All object keys must match").
                    value["album"] = song.album.map { $0 as Any } ?? NSNull()
                    return value
                }
                do {
                    try await send("/rest/v1/shared_playlist_tracks", method: "POST", body: body, prefer: "return=minimal")
                } catch {
                    // No playlist with only a title: take it away again.
                    try? await send("/rest/v1/shared_playlists?id=eq.\(idText)", method: "DELETE", prefer: "return=minimal")
                    throw error
                }
            }
            if asCopy || playlist.smartDefinition != nil {
                var copy = library.createPlaylist(name: playlist.displayName(), imageData: playlist.imageData)
                copy.songIDs = songs.map(\.id)
                copy.onlineID = id
                if let i = library.playlists.firstIndex(where: { $0.id == copy.id }) { library.playlists[i] = copy }
            } else if let i = library.playlists.firstIndex(where: { $0.id == playlist.id }) {
                library.playlists[i].onlineID = id
            }
            var synced = syncedSongs
            synced[id.uuidString] = songs.map(\.id.uuidString)
            syncedSongs = synced
            sharedPlaylists = (try? await rpc("echo_shared_playlists")) ?? sharedPlaylists
            return sharedPlaylists.first { $0.id == id }
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func createSharedPlaylist(name: String) async -> OnlineSharedPlaylist? {
        let playlist = MusicLibraryManager.shared.createPlaylist(name: name)
        let shared = await share(playlist, asCopy: false)
        if shared == nil { MusicLibraryManager.shared.deletePlaylist(playlist) }
        return shared
    }

    func joinPlaylist(code: String) async -> Bool {
        let result: UUID?? = try? await rpc("echo_join_playlist", ["invite": code])
        guard (result ?? nil) != nil else { return false }
        await refresh()
        return true
    }

    func invite(_ friend: UUID, to playlist: UUID) async {
        try? await send("/rest/v1/shared_playlist_members", method: "POST",
                        body: ["playlist_id": playlist.uuidString.lowercased(), "user_id": friend.uuidString.lowercased()], prefer: "return=minimal")
        sharedPlaylists = (try? await rpc("echo_shared_playlists")) ?? sharedPlaylists
    }

    /// Leaves a shared playlist (the owner deletes it for everyone). The songs stay in the library.
    func leave(_ playlist: OnlineSharedPlaylist) async {
        guard let me = session?.userID else { return }
        if playlist.owner == me {
            try? await send("/rest/v1/shared_playlists?id=eq.\(playlist.id.uuidString.lowercased())", method: "DELETE", prefer: "return=minimal")
        } else {
            try? await send("/rest/v1/shared_playlist_members?playlist_id=eq.\(playlist.id.uuidString.lowercased())&user_id=eq.\(me.uuidString.lowercased())",
                            method: "DELETE", prefer: "return=minimal")
        }
        let library = MusicLibraryManager.shared
        if let i = library.playlists.firstIndex(where: { $0.onlineID == playlist.id }) { library.playlists[i].onlineID = nil }
        await refresh()
    }

    func sharedPlaylist(for playlist: Playlist) -> OnlineSharedPlaylist? {
        guard let online = playlist.onlineID else { return nil }
        return sharedPlaylists.first { $0.id == online }
    }

    // MARK: Live rooms

    func createRoom(name: String) async -> Bool {
        do {
            let data = try await send("/rest/v1/rooms", method: "POST", body: ["name": name], prefer: "return=representation")
            guard let row = (try JSONSerialization.jsonObject(with: data) as? [[String: Any]])?.first,
                  let id = (row["id"] as? String).flatMap(UUID.init(uuidString:)) else { return false }
            enterRoom(id)
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func joinRoom(code: String) async -> Bool {
        let digits = code.filter(\.isNumber)
        let result: UUID?? = try? await rpc("echo_join_room", ["room_code": digits])
        guard let id = result ?? nil else { return false }
        enterRoom(id)
        return true
    }

    func joinRoom(_ room: OnlineLiveRoom) async -> Bool { await joinRoom(code: room.code) }

    private func enterRoom(_ id: UUID) {
        roomLoop?.cancel()
        roomLoop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.pollRoom(id)
                if self.room == nil || self.room?.active == false { break }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func leaveRoom() async {
        guard let room, let me = session?.userID else { leaveRoomLocally(); return }
        if room.host == me {
            try? await send("/rest/v1/rooms?id=eq.\(room.id.uuidString.lowercased())", method: "PATCH", body: ["active": false], prefer: "return=minimal")
        } else {
            try? await send("/rest/v1/room_members?room_id=eq.\(room.id.uuidString.lowercased())&user_id=eq.\(me.uuidString.lowercased())", method: "DELETE", prefer: "return=minimal")
        }
        leaveRoomLocally()
        liveRooms = (try? await rpc("echo_live_rooms")) ?? liveRooms
    }

    private func leaveRoomLocally() {
        roomLoop?.cancel(); roomLoop = nil
        room = nil
        roomMissingTrack = nil
    }

    func sendMessage(_ text: String) async {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let room, !body.isEmpty else { return }
        try? await send("/rest/v1/room_messages", method: "POST", body: ["room_id": room.id.uuidString.lowercased(), "body": String(body.prefix(500))], prefer: "return=minimal")
        await pollRoom(room.id)
    }

    func queueInRoom(_ song: Song) async {
        guard let room else { return }
        try? await rpcVoid("echo_room_queue", ["room": room.id.uuidString.lowercased(), "song": OnlineTrack(song, duration: nil).json])
        await pollRoom(room.id)
    }

    /// The host plays a song for the room.
    func playInRoom(_ song: Song, queue: [Song] = []) {
        let library = MusicLibraryManager.shared
        guard let url = library.getURL(for: song) else { return }
        AudioPlayerManager.shared.play(song: song, url: url, queue: queue)
        lastHostPush = .distantPast
    }

    private func pollRoom(_ id: UUID) async {
        let result: OnlineRoomState?? = try? await rpc("echo_room", ["room": id.uuidString.lowercased()])
        guard let result else { return }
        guard let state = result else { leaveRoomLocally(); return }
        room = state
        clockOffset = state.now.timeIntervalSinceNow
        if state.host == session?.userID { await pushHostState(state) } else { follow(state) }
    }

    /// The host's player is the room: song, play/pause and position go up when they change.
    private func pushHostState(_ state: OnlineRoomState) async {
        let player = AudioPlayerManager.shared
        let song = player.currentSong.flatMap { $0.podcastEpisodeID == nil ? $0 : nil }
        let track = song.map { OnlineTrack($0, duration: player.duration) }
        let serverNow = Date().addingTimeInterval(clockOffset)
        let drift = abs(state.livePosition(serverNow: serverNow) - player.currentTime)
        let changed = track?.key != state.track?.key || player.isPlaying != state.playing || drift > 3
        guard changed || Date().timeIntervalSince(lastHostPush) > 20 else { return }
        lastHostPush = Date()
        var body: [String: Any] = ["playing": player.isPlaying && song != nil, "position": player.currentTime, "updated_at": OnlineJSON.string(serverNow)]
        body["track"] = track?.json ?? NSNull()
        // A queued song that is now playing leaves the queue.
        if let track, let index = state.queue.firstIndex(where: { $0.track.key == track.key }) {
            var queue = state.queue
            queue.remove(at: index)
            body["queue"] = queue.map { item -> [String: Any] in
                var value = item.track.json
                if let by = item.by { value["by"] = by.uuidString.lowercased() }
                return value
            }
        }
        try? await send("/rest/v1/rooms?id=eq.\(state.id.uuidString.lowercased())", method: "PATCH", body: body, prefer: "return=minimal")
    }

    /// A listener plays the host's song from their own library, at the host's position.
    private func follow(_ state: OnlineRoomState) {
        let player = AudioPlayerManager.shared
        guard let track = state.track else {
            roomMissingTrack = nil
            if player.isPlaying, !state.playing { player.togglePlayPause() }
            return
        }
        let library = MusicLibraryManager.shared
        guard let song = library.songs.first(where: { $0.podcastEpisodeID == nil && $0.onlineKey == track.key }) else {
            roomMissingTrack = track
            if player.isPlaying { player.togglePlayPause() }
            return
        }
        roomMissingTrack = nil
        let target = state.livePosition(serverNow: Date().addingTimeInterval(clockOffset))
        if player.currentSong?.id != song.id {
            guard state.playing, let url = library.getURL(for: song) else { return }
            player.play(song: song, url: url, queue: [])
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                player.seek(to: target + 0.6)
            }
            return
        }
        if state.playing != player.isPlaying { player.togglePlayPause() }
        if state.playing, abs(player.currentTime - target) > 3 { player.seek(to: target) }
    }

    // MARK: Downloads for songs a friend has and this library does not

    func download(_ tracks: [OnlineTrack], title: String, playlistID: UUID? = nil, ask: ((MornyeDownloadRequest) -> Void)?) {
        guard !tracks.isEmpty else { return }
        FetchDownloadChoice.gate(title: title, subtitle: nil, coverURL: tracks.first?.artworkURL, count: tracks.count, ask: ask) {
            var matched: [OnlineMusicTrack] = []
            for track in tracks {
                if let match = await EchoShareReceiver.match(EchoShareTrack(title: track.title, artist: track.artist, album: track.album, duration: track.duration)) {
                    matched.append(match)
                }
            }
            _ = await CatalogDownloads.shared.enqueue(matched, playlistID: playlistID)
        }
    }

    func localSong(for track: OnlineTrack) -> Song? {
        MusicLibraryManager.shared.songs.first { $0.podcastEpisodeID == nil && $0.onlineKey == track.key }
    }

    func play(_ track: OnlineTrack) -> Bool {
        guard let song = localSong(for: track), let url = MusicLibraryManager.shared.getURL(for: song) else { return false }
        AudioPlayerManager.shared.play(song: song, url: url, queue: [])
        return true
    }
}

private extension String {
    /// "profiles?…" → "/rest/v1/profiles?…"
    var restPath: String { "/rest/v1/" + self }
}
