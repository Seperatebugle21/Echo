// Adapted from ByeTunes by EduAlexxis (MIT License, https://github.com/EduAlexxis/ByeTunes).
// See Bridge/BridgeLicenses.swift for the full notice.

import Foundation
import IDevice
import Darwin
import Combine
import UIKit
import CommonCrypto
import SQLite3

// MARK: - Device Files
extension BridgeDevice {
    func getDeviceProductVersion() -> String? {
        var lockdownd: LockdowndClientHandle?
        let err = connectLockdownClient(&lockdownd)
        
        guard err == IdeviceSuccess, let client = lockdownd else {
            return nil
        }
        defer { lockdownd_client_free(client) }
        
        var plist: plist_t?
        let valErr = lockdownd_get_value(client, "ProductVersion", nil, &plist)
        
        guard valErr == IdeviceSuccess, let versionPlist = plist else {
            return nil
        }
        defer { plist_free(versionPlist) }
        
        var cString: UnsafeMutablePointer<CChar>?
        plist_get_string_val(versionPlist, &cString)
        
        if let cString = cString {
            let version = String(cString: cString)
            plist_mem_free(cString)
            return version
        }
        
        return nil
    }
    
    func getDatabaseVersion() -> BridgeDatabaseVersion {
        guard let versionString = getDeviceProductVersion() else {
            BridgeLog.log("[BridgeDevice] Could not detect version, defaulting to iOS 16/26 schema")
            return .ios(16)
        }
        
        BridgeLog.log("[BridgeDevice] Detected device version: \(versionString)")
        let components = versionString.split(separator: ".").compactMap { Int($0) }
        guard let major = components.first else { return .ios(16) }
        let minor = components.count > 1 ? components[1] : 0
        let patch = components.count > 2 ? components[2] : 0
        
        return .ios(major, minor: minor, patch: patch)
    }

    
    
    
    
    
    
    
}
