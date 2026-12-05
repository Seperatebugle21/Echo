import Foundation
import Combine

public protocol SignedSessionProtocol {
    var sessionID: String { get }
    var expiresAt: Date { get }
    func isValid() -> Bool
    func refresh() async throws -> SignedSessionProtocol
}

public class SignedSessionV1: SignedSessionProtocol {
    public let sessionID: String
    public let expiresAt: Date
    private let tokenProvider: () async throws -> String
    
    public init(sessionID: String, expiresAt: Date, tokenProvider: @escaping () async throws -> String) {
        self.sessionID = sessionID
        self.expiresAt = expiresAt
        self.tokenProvider = tokenProvider
    }
    
    public func isValid() -> Bool {
        return Date() < expiresAt
    }
    
    public func refresh() async throws -> SignedSessionProtocol {
        let newToken = try await tokenProvider()
        return SignedSessionV1(
            sessionID: UUID().uuidString,
            expiresAt: Date().addingTimeInterval(3600),
            tokenProvider: tokenProvider
        )
    }
}