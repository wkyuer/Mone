import Combine
import CryptoKit
import Foundation
import Network

public final class LanSync: ObservableObject {
    @Published public private(set) var connectedPeers: [String] = []
    @Published public private(set) var isRunning = false
    @Published public private(set) var lastError: String?

    public var onClip: ((WireClip) -> Void)?

    private let serviceType = "_qclip._tcp"
    private let queue = DispatchQueue(label: "com.local.mone.lan")
    private let deviceID: String
    private var settings: SyncSettings
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var peers: [Peer] = []
    private var discovered: [String: NWEndpoint] = [:]
    private var retryTimer: DispatchSourceTimer?
    private var key: SymmetricKey?
    private var fingerprint: String = ""
    private var running = false

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    public init(deviceID: String, settings: SyncSettings) {
        self.deviceID = deviceID
        self.settings = settings
        self.key = Self.makeKey(settings.normalizedCode)
        self.fingerprint = Self.fingerprint(settings.normalizedCode)
    }

    public func update(settings newSettings: SyncSettings) {
        queue.async { [weak self] in
            guard let self else { return }
            let old = self.settings
            self.settings = newSettings
            self.key = Self.makeKey(newSettings.normalizedCode)
            self.fingerprint = Self.fingerprint(newSettings.normalizedCode)

            let changed = old.enabled != newSettings.enabled
                || old.normalizedCode != newSettings.normalizedCode
                || old.effectiveDeviceName != newSettings.effectiveDeviceName
            guard changed else { return }

            if self.running {
                self.stopLocked()
            }
            if newSettings.enabled {
                self.startLocked()
            }
        }
    }

    public func start() {
        queue.async { [weak self] in
            self?.startLocked()
        }
    }

    public func stop() {
        queue.async { [weak self] in
            self?.stopLocked()
        }
    }

    public func broadcast(_ clip: WireClip) {
        queue.async { [weak self] in
            guard let self, self.running else { return }
            let envelope = Envelope(kind: .clip, deviceId: self.deviceID, deviceName: self.settings.effectiveDeviceName, clip: clip)
            guard let frame = self.seal(envelope) else { return }
            for peer in self.peers where peer.isReady && !peer.isClosed {
                peer.connection.send(content: frame, completion: .contentProcessed { [weak self, weak peer] error in
                    if error != nil, let peer {
                        self?.drop(peer)
                    }
                })
            }
        }
    }

    // MARK: - Lifecycle

    private func startLocked() {
        guard !running else { return }
        guard settings.enabled, !settings.normalizedCode.isEmpty else {
            publish { self.isRunning = false }
            return
        }

        running = true
        publish {
            self.isRunning = true
            self.lastError = nil
        }
        startListener()
        startBrowser()
        startRetryTimer()
    }

    private func stopLocked() {
        guard running else { return }
        running = false
        retryTimer?.cancel()
        retryTimer = nil
        browser?.cancel()
        browser = nil
        listener?.cancel()
        listener = nil
        discovered.removeAll()
        for peer in peers {
            peer.close()
        }
        peers.removeAll()
        publish {
            self.isRunning = false
            self.connectedPeers = []
            self.lastError = nil
        }
    }

    private func startListener() {
        do {
            let parameters = NWParameters.tcp
            parameters.includePeerToPeer = true
            let txt = NWTXTRecord([
                "id": deviceID,
                "name": settings.effectiveDeviceName,
                "g": fingerprint
            ])
            let listener = try NWListener(using: parameters)
            listener.service = NWListener.Service(
                name: settings.effectiveDeviceName,
                type: serviceType,
                txtRecord: txt
            )
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .failed(let error):
                    self.publish { self.lastError = "局域网监听失败：\(error.localizedDescription)" }
                case .cancelled:
                    break
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            publish { self.lastError = "无法启动局域网监听：\(error.localizedDescription)" }
        }
    }

    private func startBrowser() {
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: serviceType, domain: nil), using: parameters)
        browser.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            if case .failed(let error) = state {
                self.publish { self.lastError = "局域网发现失败：\(error.localizedDescription)" }
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.handleResults(results)
        }
        self.browser = browser
        browser.start(queue: queue)
    }

    private func startRetryTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 4, repeating: 4)
        timer.setEventHandler { [weak self] in
            guard let self, self.running else { return }
            for (peerID, endpoint) in self.discovered {
                let connected = self.peers.contains { $0.peerID == peerID && !$0.isClosed }
                if !connected {
                    self.connect(to: endpoint, peerID: peerID)
                }
            }
        }
        timer.resume()
        retryTimer = timer
    }

    // MARK: - Discovery

    private func handleResults(_ results: Set<NWBrowser.Result>) {
        var found: [String: NWEndpoint] = [:]
        for result in results {
            guard case .bonjour(let txt) = result.metadata,
                  case .string(let peerID)? = txt.getEntry(for: "id"),
                  peerID != deviceID,
                  case .string(let group)? = txt.getEntry(for: "g"),
                  group == fingerprint else {
                continue
            }
            found[peerID] = result.endpoint
        }
        discovered = found

        for (peerID, endpoint) in found {
            let connected = peers.contains { $0.peerID == peerID && !$0.isClosed }
            if !connected {
                connect(to: endpoint, peerID: peerID)
            }
        }
    }

    private func connect(to endpoint: NWEndpoint, peerID: String) {
        if peers.contains(where: { $0.peerID == peerID && !$0.isClosed }) { return }
        let connection = NWConnection(to: endpoint, using: .tcp)
        let peer = Peer(connection: connection, peerID: peerID, isOutgoing: true)
        peers.append(peer)
        setup(peer)
        connection.start(queue: queue)
    }

    private func accept(_ connection: NWConnection) {
        let peer = Peer(connection: connection, peerID: nil, isOutgoing: false)
        peers.append(peer)
        setup(peer)
        connection.start(queue: queue)
    }

    // MARK: - Connection

    private func setup(_ peer: Peer) {
        peer.connection.stateUpdateHandler = { [weak self, weak peer] state in
            guard let self, let peer else { return }
            switch state {
            case .ready:
                peer.isReady = true
                self.sendHello(to: peer)
                self.receive(on: peer)
            case .failed, .cancelled:
                self.drop(peer)
            default:
                break
            }
        }
    }

    private func sendHello(to peer: Peer) {
        let envelope = Envelope(
            kind: .hello,
            deviceId: deviceID,
            deviceName: settings.effectiveDeviceName,
            clip: nil
        )
        send(envelope, to: peer)
    }

    private func send(_ envelope: Envelope, to peer: Peer) {
        guard let frame = seal(envelope) else { return }
        peer.connection.send(content: frame, completion: .contentProcessed { [weak self, weak peer] error in
            if error != nil, let peer {
                self?.drop(peer)
            }
        })
    }

    private func receive(on peer: Peer) {
        peer.connection.receive(minimumIncompleteLength: 1, maximumLength: 128 * 1024) { [weak self, weak peer] data, _, isComplete, error in
            guard let self, let peer else { return }
            if let data, !data.isEmpty {
                peer.buffer.append(data)
                self.process(peer)
            }
            if error != nil || isComplete {
                self.drop(peer)
                return
            }
            self.receive(on: peer)
        }
    }

    private func process(_ peer: Peer) {
        while peer.buffer.count >= 4 {
            let length = peer.buffer.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            guard length > 0, length <= 16 * 1024 * 1024 else {
                drop(peer)
                return
            }
            let total = 4 + Int(length)
            guard peer.buffer.count >= total else { return }
            let payload = peer.buffer.subdata(in: 4..<total)
            peer.buffer.removeSubrange(0..<total)
            guard let envelope = open(payload) else {
                drop(peer)
                return
            }
            handle(envelope, from: peer)
        }
    }

    private func handle(_ envelope: Envelope, from peer: Peer) {
        switch envelope.kind {
        case .hello:
            guard let peerID = envelope.deviceId, peerID != deviceID else {
                drop(peer)
                return
            }
            if let existing = peers.first(where: { $0 !== peer && $0.peerID == peerID && !$0.isClosed }) {
                let preferOutgoing = deviceID < peerID
                let keepNew = peer.isOutgoing == preferOutgoing
                if keepNew {
                    drop(existing)
                } else {
                    drop(peer)
                    return
                }
            }
            peer.peerID = peerID
            peer.name = envelope.deviceName ?? "Mac"
            publishPeers()
        case .clip:
            guard let clip = envelope.clip else { return }
            publish { self.onClip?(clip) }
        }
    }

    private func drop(_ peer: Peer) {
        peer.close()
        peers.removeAll { $0 === peer }
        publishPeers()
    }

    private func publishPeers() {
        let names = peers
            .filter { !$0.isClosed && $0.peerID != nil }
            .map { $0.name.isEmpty ? ($0.peerID ?? "Mac") : $0.name }
        let unique = Array(Set(names)).sorted()
        publish { self.connectedPeers = unique }
    }

    private func publish(_ block: @escaping () -> Void) {
        DispatchQueue.main.async(execute: block)
    }

    // MARK: - Crypto

    private func seal(_ envelope: Envelope) -> Data? {
        guard let key else { return nil }
        guard let json = try? encoder.encode(envelope),
              let box = try? ChaChaPoly.seal(json, using: key) else {
            return nil
        }
        var frame = Data()
        var length = UInt32(box.combined.count).bigEndian
        frame.append(Data(bytes: &length, count: 4))
        frame.append(box.combined)
        return frame
    }

    private func open(_ payload: Data) -> Envelope? {
        guard let key,
              let box = try? ChaChaPoly.SealedBox(combined: payload),
              let json = try? ChaChaPoly.open(box, using: key) else {
            return nil
        }
        return try? decoder.decode(Envelope.self, from: json)
    }

    private static func makeKey(_ code: String) -> SymmetricKey? {
        guard !code.isEmpty else { return nil }
        let digest = SHA256.hash(data: Data(("key:" + code).utf8))
        return SymmetricKey(data: Data(digest))
    }

    private static func fingerprint(_ code: String) -> String {
        guard !code.isEmpty else { return "" }
        let digest = SHA256.hash(data: Data(("group:" + code).utf8))
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Types

    private struct Envelope: Codable {
        enum Kind: String, Codable {
            case hello
            case clip
        }

        var kind: Kind
        var deviceId: String?
        var deviceName: String?
        var clip: WireClip?
    }

    private final class Peer {
        let connection: NWConnection
        var peerID: String?
        var name: String = ""
        let isOutgoing: Bool
        var buffer = Data()
        var isReady = false
        var isClosed = false

        init(connection: NWConnection, peerID: String?, isOutgoing: Bool) {
            self.connection = connection
            self.peerID = peerID
            self.isOutgoing = isOutgoing
        }

        func close() {
            guard !isClosed else { return }
            isClosed = true
            connection.cancel()
        }
    }
}
