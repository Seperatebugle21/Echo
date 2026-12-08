import Foundation
import WatchConnectivity

// MARK: - The Watch's side of the link with the iPhone

@MainActor
@Observable
final class WatchConnection: NSObject {
    static let shared = WatchConnection()

    /// The iPhone app answers right now (nearby, or reachable through Apple's link).
    private(set) var isReachable = false
    /// What the iPhone plays, as it last told.
    private(set) var phoneState: WatchPhoneState?
    /// The cover of the iPhone's song.
    private(set) var phoneArtwork: (id: UUID, data: Data)?

    @ObservationIgnored private var session: WCSession?

    func start() {
        guard WCSession.isSupported(), session == nil else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        self.session = session
    }

    private var active: WCSession? {
        guard let session, session.activationState == .activated else { return nil }
        return session
    }

    // MARK: Sending

    /// A command for the iPhone. Fails right away when the iPhone does not answer.
    func send(_ command: WatchCommand, failed: (() -> Void)? = nil) {
        guard let session = active, session.isReachable else { failed?(); return }
        session.sendMessage(WatchLink.message(.command, command), replyHandler: { reply in
            let data = reply[WatchLink.payloadKey] as? Data
            Task { @MainActor in
                if let state = WatchLink.decode(WatchPhoneState.self, from: data) { self.apply(state) }
            }
        }, errorHandler: { _ in
            Task { @MainActor in failed?() }
        })
    }

    /// A request that waits for the iPhone when it is not around (downloads, kept playlists).
    func queue(_ command: WatchCommand) {
        guard let session = active else { return }
        if session.isReachable {
            send(command) { session.transferUserInfo(WatchLink.message(.command, command)) }
        } else {
            session.transferUserInfo(WatchLink.message(.command, command))
        }
    }

    /// What is on this Watch, for the iPhone's settings.
    func reportDevice() {
        guard let session = active else { return }
        let library = WatchLibrary.shared
        var context = WatchLink.message(.device, WatchDeviceState(downloadedIDs: Array(library.downloads.keys), bytes: library.downloadBytes))
        context["catalogRevision"] = library.catalog?.revision ?? ""
        try? session.updateApplicationContext(context)
    }

    // MARK: Receiving

    private func apply(_ state: WatchPhoneState) {
        let started = state.isPlaying && phoneState?.isPlaying != true
        phoneState = state
        WatchModel.shared.accentHex = state.accentHex
        WatchModel.shared.phoneStateArrived(state)
        WatchLibrary.shared.keptPlaylistIDs = Set(state.keptPlaylistIDs)
        WatchLibrary.shared.phoneSending(state.sendingIDs)
        // Something started on the iPhone: the Watch shows its controls first.
        if started { WatchModel.shared.phoneStartedPlaying() }
    }

    private func receive(kind: String?, payload: Data?, artwork: Data?, artworkID: String?) {
        switch kind.flatMap(WatchLink.Kind.init(rawValue:)) {
        case .state:
            if let state = WatchLink.decode(WatchPhoneState.self, from: payload) { apply(state) }
            if let artwork, let id = artworkID.flatMap(UUID.init(uuidString:)) { phoneArtwork = (id, artwork) }
        case .cancelled:
            if let ids = WatchLink.decode([UUID].self, from: payload) { WatchLibrary.shared.cancelled(ids) }
        case .remove:
            if let ids = WatchLink.decode([UUID].self, from: payload) {
                WatchLibrary.shared.remove(ids)
                reportDevice()
            }
        default:
            break
        }
    }
}

// MARK: - WCSessionDelegate

extension WatchConnection: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext
        let reachable = session.isReachable
        let kind = context[WatchLink.kindKey] as? String, payload = context[WatchLink.payloadKey] as? Data
        let artwork = context[WatchLink.artworkKey] as? Data, artworkID = context[WatchLink.artworkIDKey] as? String
        Task { @MainActor in
            self.isReachable = reachable
            self.receive(kind: kind, payload: payload, artwork: artwork, artworkID: artworkID)
            self.reportDevice()
            if reachable { self.send(.requestState) }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in
            self.isReachable = reachable
            if reachable { self.send(.requestState) }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let kind = message[WatchLink.kindKey] as? String, payload = message[WatchLink.payloadKey] as? Data
        let artwork = message[WatchLink.artworkKey] as? Data, artworkID = message[WatchLink.artworkIDKey] as? String
        Task { @MainActor in self.receive(kind: kind, payload: payload, artwork: artwork, artworkID: artworkID) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let kind = applicationContext[WatchLink.kindKey] as? String, payload = applicationContext[WatchLink.payloadKey] as? Data
        let artwork = applicationContext[WatchLink.artworkKey] as? Data, artworkID = applicationContext[WatchLink.artworkIDKey] as? String
        Task { @MainActor in self.receive(kind: kind, payload: payload, artwork: artwork, artworkID: artworkID) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        let kind = userInfo[WatchLink.kindKey] as? String, payload = userInfo[WatchLink.payloadKey] as? Data
        Task { @MainActor in self.receive(kind: kind, payload: payload, artwork: nil, artworkID: nil) }
    }

    /// Files are moved into place here: the system deletes them once this returns.
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        let metadata = file.metadata ?? [:]
        switch WatchLink.kindOf(metadata) {
        case .catalog:
            guard let target = WatchLibrary.store(catalogFile: file.fileURL) else { return }
            Task { @MainActor in
                WatchLibrary.shared.loadCatalog(from: target)
                self.reportDevice()
            }
        case .song:
            guard let info = WatchLink.decode(WatchSongFile.self, from: metadata[WatchLink.payloadKey]),
                  let target = WatchLibrary.store(songFile: file.fileURL, info: info, artwork: metadata[WatchLink.artworkKey] as? Data)
            else { return }
            Task { @MainActor in
                WatchLibrary.shared.received(info, at: target)
                WatchPlayer.shared.fileArrived(info.song.id)
                self.reportDevice()
            }
        default:
            break
        }
    }
}
