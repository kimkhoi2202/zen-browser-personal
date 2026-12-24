import CryptoKit
import Foundation

/// Hawk request signing, the scheme Firefox Sync storage nodes authenticate with.
enum Hawk {
    static func authorizationHeader(
        id: String,
        key: String,
        method: String,
        url: URL,
        timestamp: Int = Int(Date().timeIntervalSince1970),
        nonce: String = Data.secureRandom(count: 6).base64URLEncodedString(),
        ext: String? = nil
    ) -> String {
        let mac = mac(key: key, method: method, url: url, timestamp: timestamp, nonce: nonce, ext: ext)
        var header = "Hawk id=\"\(id)\", ts=\"\(timestamp)\", nonce=\"\(nonce)\""
        if let ext { header += ", ext=\"\(ext)\"" }
        return header + ", mac=\"\(mac)\""
    }

    static func mac(key: String, method: String, url: URL, timestamp: Int, nonce: String, ext: String?) -> String {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var resource = components?.percentEncodedPath ?? url.path
        if resource.isEmpty { resource = "/" }
        if let query = components?.percentEncodedQuery, !query.isEmpty {
            resource += "?\(query)"
        }
        let port = url.port ?? (url.scheme?.lowercased() == "http" ? 80 : 443)
        let normalized = [
            "hawk.1.header",
            String(timestamp),
            nonce,
            method.uppercased(),
            resource,
            (url.host ?? "").lowercased(),
            String(port),
            "", // payload hash: Sync reads carry no body
            ext ?? "",
        ].joined(separator: "\n") + "\n"

        let code = HMAC<SHA256>.authenticationCode(
            for: Data(normalized.utf8),
            using: SymmetricKey(data: Data(key.utf8))
        )
        return Data(code).base64EncodedString()
    }
}
