import Foundation
@testable import ZenSync

/// A small Sync 1.5 storage node, enough of one to exercise the Spaces writer: `meta/global`,
/// `info/configuration`, reads with `newer`, and batched uploads with `X-If-Unmodified-Since`.
/// Each server answers on its own host, so tests can run side by side.
final class FakeSyncServer: @unchecked Sendable {
    struct Request {
        let method: String
        let path: String
        let query: [String: String]
        let headers: [String: String]
        let body: Data?
    }

    struct Response {
        var status: Int
        var headers: [String: String] = [:]
        var body: Data = Data()
    }

    let host = "fake-\(UUID().uuidString.lowercased()).test"
    let bundle: SyncKeyBundle
    private let lock = NSLock()
    private var stored: [String: (payload: String, modified: Double)] = [:]
    private var batches: [String: [[String: String]]] = [:]
    private(set) var collectionModified: Double = 1_700_000_000.25
    private(set) var requests: [Request] = []

    var meta: [String: Any] = [
        "syncID": "global-sync-id",
        "storageVersion": 5,
        "engines": ["spaces": ["version": 3, "syncID": "spaces-sync-id"], "tabs": ["version": 1, "syncID": "t"]],
        "declined": [],
    ]
    var configuration: [String: Int]?
    /// Answers the n-th POST (from 0) itself instead of the server.
    var postOverride: ((Int) -> Response?)?
    /// Runs before each POST is handled, to play another device writing in between.
    var beforePost: ((FakeSyncServer, Int) -> Void)?
    private var postCount = 0

    init() throws {
        bundle = try SyncKeyBundle(
            encryptionKey: Data((0..<32).map { UInt8($0) }),
            hmacKey: Data((0..<32).map { UInt8(255 - $0) })
        )
        FakeSyncProtocol.register(self)
    }

    deinit { FakeSyncProtocol.unregister(host) }

    var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeSyncProtocol.self]
        return URLSession(configuration: configuration)
    }

    var keys: CollectionKeys {
        let cleartext = try! JSONSerialization.data(withJSONObject: [
            "default": [bundle.encryptionKey.base64EncodedString(), bundle.hmacKey.base64EncodedString()],
            "collections": [:],
        ])
        return try! CollectionKeys(cleartext: cleartext)
    }

    func access(tokenID: String = "token-1") -> SpacesStorageAccess {
        let token = SyncNodeToken(id: tokenID, key: "hawk-key", apiEndpoint: "https://\(host)/1.5/42", duration: 3600)
        return SpacesStorageAccess(client: SyncStorageClient(token: token, session: session), keys: keys)
    }

    // MARK: Seeding and inspecting

    /// Stores records as desktop would: each one encrypted, at a new collection time.
    func seed(_ bodies: [[String: Any]]) {
        lock.withLock {
            collectionModified += 1
            for body in bodies {
                let id = body["id"] as! String
                let cleartext = try! JSONSerialization.data(withJSONObject: body)
                stored[id] = (try! bundle.encrypt(cleartext: cleartext), collectionModified)
            }
        }
    }

    /// The decrypted record the server holds now.
    func record(_ id: String) -> [String: Any]? {
        lock.withLock {
            guard let payload = stored[id]?.payload else { return nil }
            return try! JSONSerialization.jsonObject(with: bundle.decrypt(payload: payload)) as? [String: Any]
        }
    }

    var posts: [Request] { lock.withLock { requests.filter { $0.method == "POST" } } }
    var allRequests: [Request] { lock.withLock { requests } }

    // MARK: Handling

    func handle(_ request: Request) -> Response {
        lock.lock()
        requests.append(request)
        lock.unlock()

        let prefix = "/1.5/42/"
        guard request.path.hasPrefix(prefix) else { return Response(status: 404) }
        let path = String(request.path.dropFirst(prefix.count))
        switch (request.method, path) {
        case ("GET", "storage/meta/global"):
            let payload = String(data: try! JSONSerialization.data(withJSONObject: meta), encoding: .utf8)!
            return json(["id": "global", "payload": payload, "modified": 1_600_000_000.0])
        case ("GET", "info/configuration"):
            guard let configuration else { return Response(status: 404) }
            return json(configuration)
        case ("GET", "storage/spaces"):
            return lock.withLock {
                let newer = request.query["newer"].flatMap(Double.init) ?? -1
                let objects = stored
                    .filter { $0.value.modified > newer }
                    .sorted { $0.key < $1.key }
                    .map { ["id": $0.key, "payload": $0.value.payload, "modified": $0.value.modified] as [String: Any] }
                var response = json(objects)
                response.headers["X-Last-Modified"] = SyncTime.format(collectionModified)
                return response
            }
        case ("POST", "storage/spaces"):
            let index = lock.withLock { () -> Int in
                defer { postCount += 1 }
                return postCount
            }
            beforePost?(self, index)
            if let override = postOverride?(index) { return override }
            return post(request)
        default:
            return Response(status: 404)
        }
    }

    private func post(_ request: Request) -> Response {
        lock.lock()
        defer { lock.unlock() }
        guard let since = request.headers["X-If-Unmodified-Since"].flatMap(Double.init) else {
            return Response(status: 400)
        }
        if collectionModified > since { return Response(status: 412) }
        let objects = (try? JSONSerialization.jsonObject(with: request.body ?? Data())) as? [[String: String]] ?? []
        let batch = request.query["batch"]
        let commit = request.query["commit"] == "true"
        var pendingObjects = objects
        var batchID: String?
        if let batch, batch != "true" {
            guard let earlier = batches[batch] else { return Response(status: 400) }
            pendingObjects = earlier + objects
            batchID = batch
        }
        guard commit else {
            let id = batchID ?? "batch-\(batches.count + 1)"
            batches[id] = pendingObjects
            return json(["batch": id, "success": objects.map { $0["id"]! }, "failed": [String: String]()], status: 202)
        }
        collectionModified += 1
        for object in pendingObjects {
            stored[object["id"]!] = (object["payload"]!, collectionModified)
        }
        if let batchID { batches[batchID] = nil }
        var response = json([
            "modified": collectionModified,
            "success": pendingObjects.map { $0["id"]! },
            "failed": [String: String](),
        ] as [String: Any])
        response.headers["X-Last-Modified"] = SyncTime.format(collectionModified)
        return response
    }

    private func json(_ value: Any, status: Int = 200) -> Response {
        Response(status: status, headers: ["Content-Type": "application/json"], body: try! JSONSerialization.data(withJSONObject: value))
    }
}

/// Routes requests for a fake server's host to it.
final class FakeSyncProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) private static var servers: [String: FakeSyncServer] = [:]
    private static let lock = NSLock()

    static func register(_ server: FakeSyncServer) {
        lock.withLock { servers[server.host] = server }
    }

    static func unregister(_ host: String) {
        lock.withLock { servers[host] = nil }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let server = Self.lock.withLock { Self.servers[url.host ?? ""] }
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            stream.close()
            body = data
        }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var query: [String: String] = [:]
        for item in components?.queryItems ?? [] { query[item.name] = item.value ?? "" }
        let headers = (request.allHTTPHeaderFields ?? [:])
        let response = server?.handle(.init(
            method: request.httpMethod ?? "GET",
            path: url.path,
            query: query,
            headers: headers,
            body: body
        )) ?? FakeSyncServer.Response(status: 500)
        let http = HTTPURLResponse(url: url, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: response.headers)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: response.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
