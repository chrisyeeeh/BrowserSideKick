import Foundation
import Network
import Observation

// MARK: - Live Chrome state, as reported by the companion extension

nonisolated struct LiveBounds: Codable, Hashable {
    var left: Int
    var top: Int
    var width: Int
    var height: Int
}

nonisolated struct LiveTab: Codable, Hashable, Identifiable {
    let id: Int
    let index: Int
    let url: String
    let title: String
    let favIconUrl: String
    let active: Bool
    let pinned: Bool
    let audible: Bool
    /// The tab group it's in; nil or -1 when it isn't in one (or the extension predates groups).
    var groupId: Int? = nil

    var group: Int? { groupId.flatMap { $0 >= 0 ? $0 : nil } }

    var displayTitle: String { title.isEmpty ? (URL(string: url)?.shortHost ?? url) : title }
}

nonisolated struct LiveWindow: Codable, Hashable, Identifiable {
    let id: Int
    let focused: Bool
    let state: String
    let incognito: Bool
    let bounds: LiveBounds
    let tabs: [LiveTab]
    /// The window's tab groups (nil from an extension that predates them).
    var groups: [LiveTabGroup]? = nil

    var activeTab: LiveTab? { tabs.first { $0.active } }
}

/// A Chrome tab group. Its tabs carry its id as `LiveTab.groupId`.
nonisolated struct LiveTabGroup: Codable, Hashable, Identifiable {
    let id: Int
    let title: String
    /// Chrome's color name: grey, blue, red, yellow, green, pink, purple, cyan or orange.
    let color: String
    /// Folded in Chrome's tab strip.
    let collapsed: Bool
}

/// One Chrome profile's extension instance.
nonisolated struct LiveProfile: Hashable {
    var key: String
    var instanceId: String
    var email: String
    var windows: [LiveWindow] = []
}

nonisolated struct BridgeError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// MARK: - Server

/// A WebSocket server on 127.0.0.1:47831 that each Chrome profile's companion extension connects to.
/// Profiles are keyed by Chrome profile directory ("Default", "Profile 1", ...) once identified.
@Observable
final class ChromeBridge {
    static let port: UInt16 = 47831
    static let extensionID = "deiejejkkaognihcbjhgaoomcphfghja"

    /// Connected profiles by profile key.
    private(set) var profiles: [String: LiveProfile] = [:]
    private(set) var listenerError: String?

    /// Called after a profile's windows change.
    @ObservationIgnored var onSnapshot: ((String) -> Void)?
    /// Maps an extension's hello (stored profile dir, email) to a profile key.
    @ObservationIgnored var resolveProfile: ((_ storedDir: String?, _ email: String, _ instanceId: String) -> String)?

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var connections: [ObjectIdentifier: Client] = [:]
    @ObservationIgnored private var nextRequestID = 1
    @ObservationIgnored private let token: String

    private final class Client {
        let connection: NWConnection
        var profileKey: String?
        var pending: [Int: (Result<Data, Error>) -> Void] = [:]
        init(_ c: NWConnection) { connection = c }
    }

    init(token: String) {
        self.token = token
    }

    func start() {
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        ws.maximumMessageSize = 16 * 1024 * 1024
        let extOrigin = "chrome-extension://\(Self.extensionID)"
        ws.setClientRequestHandler(.main) { _, headers in
            // Web pages can reach localhost too; only accept our extension's origin when one is given.
            // The per-install token in the hello message is the real check.
            let origin = headers.first { $0.name.lowercased() == "origin" }?.value
            let ok = origin == nil || origin == extOrigin
            return NWProtocolWebSocket.Response(status: ok ? .accept : .reject, subprotocol: nil, additionalHeaders: nil)
        }
        let params = NWParameters.tcp
        params.acceptLocalOnly = true
        params.allowLocalEndpointReuse = true
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        do {
            let l = try NWListener(using: params, on: NWEndpoint.Port(rawValue: Self.port)!)
            l.newConnectionHandler = { [weak self] conn in
                MainActor.assumeIsolated { self?.accept(conn) }
            }
            l.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    if case .failed(let err) = state { self?.listenerError = "Could not listen on port \(Self.port): \(err)" }
                }
            }
            l.start(queue: .main)
            listener = l
        } catch {
            listenerError = "Could not listen on port \(Self.port): \(error.localizedDescription)"
        }
    }

    private func accept(_ conn: NWConnection) {
        let client = Client(conn)
        let id = ObjectIdentifier(client)
        connections[id] = client
        conn.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed, .cancelled: self?.drop(id)
                default: break
                }
            }
        }
        conn.start(queue: .main)
        receive(id)
    }

    private func drop(_ id: ObjectIdentifier) {
        guard let client = connections.removeValue(forKey: id) else { return }
        for (_, done) in client.pending { done(.failure(BridgeError(message: "Chrome disconnected"))) }
        if let key = client.profileKey, !connections.values.contains(where: { $0.profileKey == key }) {
            profiles[key] = nil
            onSnapshot?(key)
        }
        client.connection.cancel()
    }

    private func receive(_ id: ObjectIdentifier) {
        guard let client = connections[id] else { return }
        client.connection.receiveMessage { [weak self] data, _, _, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let data, !data.isEmpty { self.handle(data, from: id) }
                if error != nil { self.drop(id) } else { self.receive(id) }
            }
        }
    }

    // MARK: Incoming

    nonisolated private struct Envelope: Decodable {
        let type: String
        let id: Int?
        let ok: Bool?
        let error: String?
        let instanceId: String?
        let profileDir: String?
        let email: String?
        let token: String?
        let version: String?
        let windows: [LiveWindow]?
    }

    /// The extension version bundled with this build of the app.
    static let bundledExtensionVersion: String? = {
        guard let url = Bundle.main.url(forResource: "manifest", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["version"] as? String
    }()
    /// Profiles told to reload this run, so a stale copy can't cause a reload loop.
    @ObservationIgnored private var reloadRequested: Set<String> = []

    private func handle(_ data: Data, from id: ObjectIdentifier) {
        guard let client = connections[id],
              let env = try? JSONDecoder().decode(Envelope.self, from: data) else { return }
        switch env.type {
        case "hello":
            guard env.token == token else { drop(id); return }
            let instance = env.instanceId ?? UUID().uuidString
            let key = resolveProfile?(env.profileDir, env.email ?? "", instance) ?? (env.profileDir ?? "instance:\(instance)")
            if let old = client.profileKey, old != key { profiles[old] = nil }
            client.profileKey = key
            var p = profiles[key] ?? LiveProfile(key: key, instanceId: instance, email: env.email ?? "")
            p.instanceId = instance
            p.email = env.email ?? ""
            profiles[key] = p
            onSnapshot?(key)
            // Chrome doesn't pick up changed files in an unpacked extension by itself.
            if let bundled = Self.bundledExtensionVersion, env.version != bundled, !reloadRequested.contains(key) {
                reloadRequested.insert(key)
                Task { try? await self.send("reload", to: key) }
            }
        case "snapshot":
            guard let key = client.profileKey, let windows = env.windows else { return }
            profiles[key]?.windows = windows.filter { !$0.incognito }
            onSnapshot?(key)
        case "reply":
            guard let rid = env.id, let done = client.pending.removeValue(forKey: rid) else { return }
            if env.ok == true {
                let result = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["result"] ?? [:]
                let resultData = (try? JSONSerialization.data(withJSONObject: result)) ?? Data("{}".utf8)
                done(.success(resultData))
            } else {
                done(.failure(BridgeError(message: env.error ?? "Chrome command failed")))
            }
        default:
            break
        }
    }

    // MARK: Outgoing

    var connectedProfileKeys: [String] { Array(profiles.keys) }

    #if DEBUG
    /// Stands in for a connected extension (README screenshots).
    func debugInject(profile: String, windows: [LiveWindow]) {
        profiles[profile] = LiveProfile(key: profile, instanceId: profile, email: "", windows: windows)
        onSnapshot?(profile)
    }
    #endif

    func isConnected(_ profileKey: String) -> Bool { profiles[profileKey] != nil }

    nonisolated struct Empty: Decodable {}

    /// Sends a command to one profile's extension and decodes its reply.
    @discardableResult
    func send<R: Decodable>(_ cmd: String, to profileKey: String, args: [String: Any] = [:], as: R.Type = Empty.self) async throws -> R {
        guard let client = connections.values.first(where: { $0.profileKey == profileKey }) else {
            throw BridgeError(message: "Chrome profile \(profileKey) is not connected")
        }
        let rid = nextRequestID
        nextRequestID += 1
        let payload: [String: Any] = ["type": "cmd", "id": rid, "cmd": cmd, "args": args]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let data: Data = try await withCheckedThrowingContinuation { cont in
            client.pending[rid] = { cont.resume(with: $0) }
            let meta = NWProtocolWebSocket.Metadata(opcode: .text)
            let ctx = NWConnection.ContentContext(identifier: "cmd", metadata: [meta])
            client.connection.send(content: body, contentContext: ctx, isComplete: true, completion: .contentProcessed { error in
                guard let error else { return }
                MainActor.assumeIsolated {
                    client.pending.removeValue(forKey: rid)?(.failure(error))
                }
            })
            // Don't hang forever if Chrome never answers.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(8))
                client.pending.removeValue(forKey: rid)?(.failure(BridgeError(message: "Chrome did not answer \(cmd)")))
            }
        }
        return try JSONDecoder().decode(R.self, from: data)
    }
}
