// Adapted from ByeTunes by EduAlexxis (MIT License, https://github.com/EduAlexxis/ByeTunes).
// See Bridge/BridgeLicenses.swift for the full notice.

import Foundation
import Darwin
import Combine
import UIKit
import SQLite3
import IDevice

let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

typealias IdevicePairingFile = OpaquePointer
typealias IdeviceProviderHandle = OpaquePointer
typealias HeartbeatClientHandle = OpaquePointer
typealias AfcClientHandle = OpaquePointer
typealias AfcFileHandle = OpaquePointer
typealias LockdowndClientHandle = OpaquePointer
typealias NotificationProxyClientHandle = OpaquePointer
typealias AdapterHandle = OpaquePointer
typealias RsdHandshakeHandle = OpaquePointer
typealias RpPairingFileHandle = OpaquePointer
typealias CoreDeviceProxyHandle = OpaquePointer
typealias ReadWriteOpaqueHandle = OpaquePointer
typealias AppServiceHandle = OpaquePointer

typealias IdeviceErrorCode = UnsafeMutablePointer<IdeviceFfiError>?

let IdeviceSuccess: IdeviceErrorCode = nil

enum PairingFileImportError: LocalizedError {
    case invalidFileType(expected: String)
    case wrongFormatForOSVersion(expected: String, detectedOther: String)

    var errorDescription: String? {
        switch self {
        case .invalidFileType(let expected):
            return bridgeText("bridge_error_invalid_file", expected)
        case .wrongFormatForOSVersion(let expected, let detectedOther):
            return bridgeText("bridge_error_wrong_file", detectedOther, expected)
        }
    }
}

/// LocalDevVPN routes this address back to the iPhone itself.
let DEVICE_HOST = "10.7.0.1"
let RP_PAIRING_PORT: UInt16 = 49152

extension DispatchSemaphore {
    func waitForTransfer(seconds: TimeInterval = 900) {
        if wait(timeout: .now() + seconds) == .timedOut {
            BridgeLog.log("[BridgeDevice] Transfer wait timed out after \(Int(seconds))s")
        }
    }
}

/// The connection to this iPhone's own lockdown services (through LocalDevVPN)
/// and the AFC file access Bridge uses to write into the Music library.
final class BridgeDevice: ObservableObject {

    // MARK: - Connection State
    @Published var heartbeatReady: Bool = false
    @Published var connectionStatus: String = "Disconnected"
    @Published var hasValidExpectedPairingFile: Bool = false
    var provider: IdeviceProviderHandle?
    var rpAdapter: AdapterHandle?
    var rpHandshake: RsdHandshakeHandle?
    var heartbeatThread: Thread?
    var heartbeatSessionID: UInt64 = 0
    var isReconnecting = false
    var pendingReconnectCompletions: [(Bool) -> Void] = []
    let reconnectCoordinationLock = NSLock()
    var autoReconnectTimer: DispatchSourceTimer?
    var lastHeartbeatAttemptStartedAt: Date = .distantPast
    let autoReconnectCheckInterval: TimeInterval = 2
    let staleHeartbeatAttemptInterval: TimeInterval = 6
    let heartbeatEstablishTimeout: TimeInterval = 20
    /// Bridge only keeps the connection alive while its screen is open.
    var keepsConnectionAlive = false

    var lastLoggedStatus: [String: String] = [:]

    func logOnce(_ message: String, key: String) {
        objc_sync_enter(self)
        let changed = lastLoggedStatus[key] != message
        if changed {
            lastLoggedStatus[key] = message
        }
        objc_sync_exit(self)

        if changed {
            BridgeLog.log(message)
        }
    }

    static let shared = BridgeDevice()

    // MARK: - Pairing Files
    var pairingFile: URL {
        regularPairingFile
    }

    /// Kept in Application Support so it does not show up in the Files app.
    var regularPairingFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Bridge", isDirectory: true)
            .appendingPathComponent("pairingFile.plist")
    }

    var rpPairingFile: URL {
        regularPairingFile.deletingLastPathComponent().appendingPathComponent("rpPairingFile.plist")
    }

    var expectedPairingFile: URL {
        requiresRPPairingTunnel ? rpPairingFile : regularPairingFile
    }

    /// From iOS 26.4, lockdown is reached through a RemotePairing tunnel, which
    /// needs an RP pairing file instead of a classic one.
    var requiresRPPairingTunnel: Bool {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        if version.majorVersion > 26 { return true }
        return version.majorVersion == 26 && version.minorVersion >= 4
    }

    var expectedPairingFileDescription: String {
        requiresRPPairingTunnel ? "RP pairing file" : "pairing file"
    }

    var expectedPairingFileTitle: String {
        requiresRPPairingTunnel ? "RP Pairing File" : "Pairing File"
    }

    var hasActiveTransport: Bool {
        if requiresRPPairingTunnel {
            return rpAdapter != nil && rpHandshake != nil
        }
        return provider != nil
    }

    // MARK: - Setup
    private init() {
        let logPath = FileManager.default.temporaryDirectory.appendingPathComponent("idevice-logs.txt").path
        let cString = strdup(logPath)
        defer { free(cString) }
        idevice_init_logger(Info, Disabled, cString)

        let folderPath = regularPairingFile.deletingLastPathComponent()
        do {
            if !FileManager.default.fileExists(atPath: folderPath.path) {
                try FileManager.default.createDirectory(at: folderPath, withIntermediateDirectories: true)
            }
        } catch {
            BridgeLog.log("[BridgeDevice] Error creating pairing directory: \(error)")
        }
        refreshExpectedPairingFileState()
    }

    /// Starts reconnecting on its own while Bridge is open.
    func beginKeepingConnectionAlive() {
        keepsConnectionAlive = true
        installAutoReconnectWatcher()
        if hasValidExpectedPairingFile && !heartbeatReady {
            startHeartbeat(forceReconnect: true)
        }
    }

    func stopKeepingConnectionAlive() {
        keepsConnectionAlive = false
        autoReconnectTimer?.cancel()
        autoReconnectTimer = nil
    }

    func installAutoReconnectWatcher() {
        guard autoReconnectTimer == nil else { return }

        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.main)
        timer.schedule(deadline: .now() + autoReconnectCheckInterval, repeating: autoReconnectCheckInterval)
        timer.setEventHandler { [weak self] in
            guard let self, self.keepsConnectionAlive else { return }
            guard UIApplication.shared.applicationState == .active else { return }

            self.refreshExpectedPairingFileState()
            guard self.hasValidExpectedPairingFile else { return }

            let timeSinceLastAttempt = Date().timeIntervalSince(self.lastHeartbeatAttemptStartedAt)
            let connectingIsStale =
                self.connectionStatus == "Connecting..."
                && timeSinceLastAttempt >= self.staleHeartbeatAttemptInterval

            guard self.connectionStatus != "Connecting..." || connectingIsStale else { return }

            if self.connectionStatus != "Connecting..." {
                guard timeSinceLastAttempt >= 10.0 else { return }
            }

            let needsReconnect = !self.heartbeatReady || !self.hasActiveTransport
            guard needsReconnect else { return }

            BridgeLog.log("[BridgeDevice] Auto-reconnect: ready=\(self.heartbeatReady), transport=\(self.hasActiveTransport), status=\(self.connectionStatus)")
            self.startHeartbeat(forceReconnect: true)
        }
        timer.resume()
        autoReconnectTimer = timer
    }
}
