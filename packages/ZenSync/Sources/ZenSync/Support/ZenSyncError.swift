import Foundation

public enum ZenSyncError: Error, LocalizedError, Sendable, Equatable {
    /// The sign-in page answered for a different sign-in than the one we started.
    case stateMismatch
    /// Mozilla did not hand back the key that decrypts synced data.
    case missingSyncKey
    case malformed(String)
    case http(status: Int, body: String)
    /// The stored sign-in was revoked or the password changed. The user has to sign in again.
    case authenticationExpired
    case integrityCheckFailed
    case decryptionFailed

    public var errorDescription: String? {
        switch self {
        case .stateMismatch:
            "The sign-in page answered for a different request. Start the sign-in again."
        case .missingSyncKey:
            "Mozilla did not return the key that decrypts your synced data."
        case .malformed(let detail):
            "The sync server sent something unexpected: \(detail)"
        case .http(let status, let body):
            body.isEmpty ? "The sync server answered with status \(status)." : "The sync server answered with status \(status): \(body)"
        case .authenticationExpired:
            "Your Mozilla account sign-in has expired. Sign in again to keep syncing."
        case .integrityCheckFailed:
            "A synced record failed its integrity check, so it was not read."
        case .decryptionFailed:
            "A synced record could not be decrypted."
        }
    }
}

enum HTTP {
    static func send(_ request: URLRequest, session: URLSession) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ZenSyncError.malformed("the response was not HTTP")
        }
        return (data, http)
    }

    static func requireSuccess(_ data: Data, _ response: HTTPURLResponse) throws {
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 401 {
                throw ZenSyncError.authenticationExpired
            }
            let body = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw ZenSyncError.http(status: response.statusCode, body: body)
        }
    }

    static func postJSON(_ url: URL, body: [String: String], session: URLSession) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        let (data, response) = try await send(request, session: session)
        try requireSuccess(data, response)
        return data
    }
}
