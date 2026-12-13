#if os(macOS)
import CryptoKit
import EncipherAutoFillCore
import EncipherBridge
import EncipherUtilities
import Foundation
import Network
import OSLog

@MainActor
final class BrowserBridgeServer {
    private static var shared: BrowserBridgeServer?

    static func startIfNeeded(model: AppModel) {
        guard shared == nil, !VaultEnvironment.isUITesting, let suffixList = PublicSuffixList.bundled else { return }
        let server = BrowserBridgeServer(handler: BridgeHandler(vault: model, matcher: DomainMatcher(suffixList: suffixList)))
        server.start()
        BrowserHostInstaller.refresh()
        shared = server
        Task { await model.start() }
    }

    private let handler: BridgeHandler
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: BridgeConnection] = [:]

    private init(handler: BridgeHandler) {
        self.handler = handler
    }

    private func start() {
        guard let url = BridgeSocket.url(appIdentifierPrefix: VaultEnvironment.appIdentifierPrefix) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Another running copy already serves the socket; replacing it would orphan that copy's listener.
        guard !Self.isListening(at: url.path) else { return }
        try? FileManager.default.removeItem(at: url)
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .unix(path: url.path)
        guard let listener = try? NWListener(using: parameters) else { return }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    private static func isListening(at path: String) -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8.prefix($0.count - 1)) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        } == 0
    }

    private func accept(_ connection: NWConnection) {
        let bridge = BridgeConnection(connection: connection, handler: handler) { [weak self] closed in
            self?.connections[ObjectIdentifier(closed)] = nil
        }
        connections[ObjectIdentifier(bridge)] = bridge
        bridge.start()
    }
}

/// One helper process, i.e. one browser profile. Frames are handled one at a time, in order.
@MainActor
private final class BridgeConnection {
    private static let logger = Logger(subsystem: "com.ekohe.encipher", category: "browser")
    private static var isPairing = false

    private let connection: NWConnection
    private let handler: BridgeHandler
    private let onClose: (BridgeConnection) -> Void
    private var reader = FrameReader()
    private var queue: Task<Void, Never>?

    init(connection: NWConnection, handler: BridgeHandler, onClose: @escaping (BridgeConnection) -> Void) {
        self.connection = connection
        self.handler = handler
        self.onClose = onClose
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed, .cancelled: self?.close()
                default: break
                }
            }
        }
        connection.start(queue: .main)
        receive()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let data, !data.isEmpty {
                    guard let frames = try? self.reader.append(data) else { return self.close() }
                    frames.forEach(self.enqueue)
                }
                if isComplete || error != nil { self.close() } else { self.receive() }
            }
        }
    }

    private func enqueue(_ frame: Data) {
        let previous = queue
        queue = Task {
            await previous?.value
            await self.process(frame)
        }
    }

    private func close() {
        connection.cancel()
        onClose(self)
    }

    private func process(_ frame: Data) async {
        switch BridgeIncoming(frame) {
        case .control(let message) where message.type == "pair":
            await pair(message)
        case .envelope(let envelope):
            await respond(to: envelope)
        default:
            send(ControlMessage(type: "badMessage"))
        }
    }

    private func pair(_ request: ControlMessage) async {
        guard !Self.isPairing, let browser = request.browser.map({ String($0.prefix(40)) }), let extensionKey = request.publicKey,
              (try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: extensionKey)) != nil,
              let wordlist = try? PasswordGenerator.wordlist()
        else { return send(ControlMessage(type: "pairDeclined")) }
        Self.isPairing = true
        defer { Self.isPairing = false }

        let privateKey = Curve25519.KeyAgreement.PrivateKey()
        let appKey = privateKey.publicKey.rawRepresentation
        let pairID = UUID().uuidString
        send(ControlMessage(type: "pairing", pairID: pairID, publicKey: appKey))
        let code = PairingCode.words(appPublicKey: appKey, extensionPublicKey: extensionKey, wordlist: wordlist)
        guard BrowserBridgeDialogs.approvePairing(browser: browser, code: code),
              let key = try? BridgeKeys.sessionKey(privateKey: privateKey, peerPublicKey: extensionKey,
                                                   appPublicKey: appKey, extensionPublicKey: extensionKey)
        else { return send(ControlMessage(type: "pairDeclined", pairID: pairID)) }
        guard BrowserPairings.save(BrowserPairing(id: pairID, browser: browser, extensionPublicKey: extensionKey,
                                                  key: key.withUnsafeBytes { Data($0) }, lastSeq: 0, connectedAt: .now))
        else { return send(ControlMessage(type: "pairDeclined", pairID: pairID)) }
        send(ControlMessage(type: "paired", pairID: pairID))
    }

    private func respond(to envelope: Envelope) async {
        guard envelope.v == BridgeProtocol.version else { return send(ControlMessage(type: "versionMismatch")) }
        guard let pairings = BrowserPairings.load() else {
            return send(ControlMessage(type: "appUnavailable", pairID: envelope.pairID))
        }
        guard var pairing = pairings.first(where: { $0.id == envelope.pairID }) else {
            return send(ControlMessage(type: "notPaired", pairID: envelope.pairID))
        }
        var channel = BridgeChannel(pairID: pairing.id, key: SymmetricKey(data: pairing.key), lastSeq: pairing.lastSeq)
        let plaintext: Data
        do {
            plaintext = try channel.openRequest(envelope)
        } catch {
            Self.logger.error("Rejected request for pairing \(envelope.pairID, privacy: .public): \(String(describing: error), privacy: .public)")
            return send(ControlMessage(type: "badMessage", pairID: envelope.pairID))
        }
        guard let request = try? JSONDecoder().decode(BridgeRequest.self, from: plaintext) else {
            Self.logger.error("Undecodable request for pairing \(envelope.pairID, privacy: .public)")
            return send(ControlMessage(type: "badMessage", pairID: envelope.pairID))
        }
        pairing.lastSeq = channel.lastSeq
        pairing.lastUsedAt = .now
        guard BrowserPairings.save(pairing) else {
            return send(ControlMessage(type: "appUnavailable", pairID: envelope.pairID))
        }

        let response = await handler.handle(request)
        // Disconnected while a dialog was open: the answer must not reach the browser.
        guard BrowserPairings.load()?.contains(where: { $0.id == pairing.id }) ?? true,
              let body = try? JSONEncoder().encode(response),
              let sealed = try? channel.sealResponse(body, seq: envelope.seq)
        else { return send(ControlMessage(type: "notPaired", pairID: pairing.id)) }
        send(sealed)
    }

    private func send(_ message: some Encodable) {
        guard let json = try? JSONEncoder().encode(message) else { return }
        connection.send(content: Frame.encode(json), completion: .idempotent)
    }
}
#endif
