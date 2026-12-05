import Foundation

public struct SessionGrant {
    public let grantID: String
    public let scope: [String]
    public let expiresAt: Date
    public let token: String
    
    public init(grantID: String, scope: [String], expiresAt: Date, token: String) {
        self.grantID = grantID
        self.scope = scope
        self.expiresAt = expiresAt
        self.token = token
    }
    
    public func isValid() -> Bool {
        return Date() < expiresAt
    }
}

public class SessionGrantManager {
    private var grants: [String: SessionGrant] = [:]
    private let lock = NSLock()
    
    public func addGrant(_ grant: SessionGrant) {
        lock.lock()
        defer { lock.unlock() }
        grants[grant.grantID] = grant
    }
    
    public func getGrant(id: String) -> SessionGrant? {
        lock.lock()
        defer { lock.unlock() }
        return grants[id]
    }
    
    public func removeGrant(id: String) {
        lock.lock()
        defer { lock.unlock() }
        grants.removeValue(forKey: id)
    }
    
    public func hasScope(for grantID: String, scope: String) -> Bool {
        guard let grant = getGrant(id: grantID) else { return false }
        return grant.scope.contains(scope)
    }
}