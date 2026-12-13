import CryptoKit
import OripaneCore
import Foundation
import Network

/// The TCP control channel: listens (and advertises over Bonjour), runs pairing and
/// authentication in the clear, then hands an authenticated, sealed connection to the host.
final class ControlServer {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "oripane.control")
    private let store: PairingStore
    private let approver: Approver
    private var connections: [ObjectIdentifier: ControlConnection] = [:]
    var onEstablished: ((ControlConnection) -> Void)?
    var onReady: (() -> Void)?
    /// Without it a failed listener ends the process, as a command run from a terminal should.
    var onFailure: ((NWError) -> Void)?
    /// Connections that have not authenticated yet, pairing questions included (the approver
    /// lets at most four wait), so a phone still gets in beside a few strangers.
    private static let maxUnauthenticated = 8

    init(port: UInt16, store: PairingStore, approver: Approver, advertise: Bool, name: String, hostId: Data) throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        if let tcp = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
            tcp.noDelay = true
            // A phone that vanished while the pairing question is open has no session to time out.
            tcp.enableKeepalive = true
            tcp.keepaliveIdle = 5
            tcp.keepaliveInterval = 2
            tcp.keepaliveCount = 3
        }
        listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
        self.store = store
        self.approver = approver
        if advertise {
            // The TXT `id` lets a phone match this service to a Mac it saved under another address.
            listener.service = NWListener.Service(name: name, type: "_oripane._tcp", txtRecord: NWTXTRecord(["id": hostId.base64EncodedString()]))
        }
    }

    func start() {
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                log("control listening port=\(self.listener.port?.rawValue ?? 0)")
                self.onReady?()
            case let .failed(e):
                log("control listener_failed reason=\(logReason(e))")
                guard let onFailure = self.onFailure else { exit(1) }
                onFailure(e)
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] nw in
            guard let self else { return }
            let unauthenticated = self.connections.values.filter { !$0.isAuthenticated }.count
            guard unauthenticated < Self.maxUnauthenticated else {
                log("control connection_refused peer=\(nw.endpoint) unauthenticated=\(unauthenticated)")
                nw.cancel()
                return
            }
            let c = ControlConnection(nw: nw, queue: self.queue, store: self.store, approver: self.approver)
            self.connections[ObjectIdentifier(c)] = c
            c.onEstablished = { [weak self] c in self?.onEstablished?(c) }
            c.onClose = { [weak self] c in self?.connections[ObjectIdentifier(c)] = nil }
            c.start()
        }
        listener.start(queue: queue)
    }

    func stop() {
        listener.cancel()
    }
}

/// A phone asking to pair: its cleaned name, the code both screens show, and the address it came from.
struct PairRequest {
    let name: String
    let code: String
    let from: String
}

/// `refused`: turned away without asking the owner, which does not count as their denial.
/// `closed`: turned away because the owner has not opened pairing; the phone is told how to.
enum PairOutcome { case allowed, denied, refused, closed }

/// Asks the person at the Mac to confirm a pairing code. The returned closure withdraws the
/// question when the phone gives up first: an Allow then would reach no one.
protocol Approver: AnyObject {
    /// Whether a new request may start now. Read on the control queue, at the request's first message.
    var acceptsPairing: Bool { get }
    func approve(_ request: PairRequest, completion: @escaping (PairOutcome) -> Void) -> () -> Void
}

final class ControlConnection {
    enum State {
        case fresh
        case pairing(priv: Curve25519.KeyAgreement.PrivateKey, commit: Data, name: String)
        case awaitingApproval
        case awaitingAuthHello
        /// Holds only what the ephemeral exchange derived; its private key is gone by then.
        case authenticating(clientId: Data, session: Handshake.Session, name: String)
        case established
        /// A refusal is on its way out; frames the client sent behind it are not read.
        case refused
        case closed
    }

    private let nw: NWConnection
    private let queue: DispatchQueue
    private let store: PairingStore
    private let approver: Approver
    private var buffer = FrameBuffer()
    private var state = State.fresh
    private var cipher: ControlCipher?
    private(set) var sessionKey = Data()
    private(set) var clientName = ""
    /// The pairing this connection authenticated with, base64 as in pairings.json.
    private(set) var clientId = ""
    private var withdrawApproval: (() -> Void)?
    /// Closes a connection that has not authenticated in time. It stops while the owner decides
    /// on a pairing, which takes as long as it takes, and starts again once they have answered.
    private var handshakeDeadline: DispatchWorkItem?
    private static let handshakeSeconds = 10
    let peer: String
    /// The peer's address without its port.
    private let peerHost: String
    var onEstablished: ((ControlConnection) -> Void)?
    var onClose: ((ControlConnection) -> Void)?
    var onMessage: (([String: Any]) -> Void)?
    var onDisconnect: (() -> Void)?

    init(nw: NWConnection, queue: DispatchQueue, store: PairingStore, approver: Approver) {
        self.nw = nw
        self.queue = queue
        self.store = store
        self.approver = approver
        peer = "\(nw.endpoint)"
        if case let .hostPort(host, _) = nw.endpoint { peerHost = "\(host)" } else { peerHost = peer }
    }

    var isAuthenticated: Bool {
        if case .established = state { return true }
        return false
    }

    private var isRefused: Bool {
        if case .refused = state { return true }
        return false
    }

    func start() {
        log("control connection peer=\(peer)")
        nw.stateUpdateHandler = { [weak self] st in
            if case .failed = st { self?.close(reason: "failed") }
            if case .cancelled = st { self?.close(reason: "cancelled") }
        }
        nw.start(queue: queue)
        armHandshakeDeadline()
        receive()
    }

    private func armHandshakeDeadline() {
        handshakeDeadline?.cancel()
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, !self.isAuthenticated else { return }
            log("control handshake_timeout peer=\(self.peer) seconds=\(Self.handshakeSeconds)")
            self.close(reason: "handshake timeout")
        }
        handshakeDeadline = deadline
        queue.asyncAfter(deadline: .now() + .seconds(Self.handshakeSeconds), execute: deadline)
    }

    private func stopHandshakeDeadline() {
        handshakeDeadline?.cancel()
        handshakeDeadline = nil
    }

    private func receive() {
        nw.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return }
            // Behind a refusal nothing is buffered or measured: a frame over the limit there would
            // close the connection before the refusal has gone out.
            if let data, !data.isEmpty, !self.isRefused {
                self.buffer.append(data)
                do {
                    while !self.isRefused, let frame = try self.buffer.next(maxLength: self.isAuthenticated ? FrameBuffer.maxFrame : FrameBuffer.maxHandshakeFrame) {
                        try self.handle(frame)
                    }
                } catch let WireError.frameTooLarge(length) {
                    log("control frame_too_large peer=\(self.peer) bytes=\(length) authenticated=\(self.isAuthenticated)")
                    self.close(reason: "frame too large")
                    return
                } catch {
                    log("control protocol_error peer=\(self.peer) error=\(error)")
                    self.close(reason: "protocol error")
                    return
                }
            }
            if done || error != nil { self.close(reason: error.map(logReason) ?? "eof"); return }
            self.receive()
        }
    }

    func send(_ message: [String: Any]) {
        queue.async { [self] in
            guard case .established = state, var c = cipher else { return }
            do {
                let sealed = try c.seal(Json.encode(message))
                cipher = c
                nw.send(content: FrameBuffer.frame(sealed), completion: .contentProcessed { _ in })
            } catch {
                log("control seal_failed error=\(error)")
            }
        }
    }

    /// Like `refuse`, for a sealed message after authentication.
    func sendThenClose(_ message: [String: Any], reason: String) {
        queue.async { [self] in
            guard case .established = state, var c = cipher, let sealed = try? c.seal(Json.encode(message)) else {
                close(reason: reason)
                return
            }
            cipher = c
            nw.send(content: FrameBuffer.frame(sealed), completion: .contentProcessed { [weak self] _ in
                self?.queue.async { self?.close(reason: reason) }
            })
        }
    }

    private func sendPlain(_ message: [String: Any]) {
        nw.send(content: FrameBuffer.frame(Json.encode(message)), completion: .contentProcessed { _ in })
    }

    /// A refusal has to reach the client before the connection goes; cancelling right after
    /// send() discards what is still queued, and the client sees a bare EOF.
    private func refuse(_ message: [String: Any], reason: String) {
        // Closing waits for the send, and the receive loop would meanwhile go on handling frames
        // already buffered behind the refused one: a pair_commit pipelined after a refused version.
        state = .refused
        nw.send(content: FrameBuffer.frame(Json.encode(message)), completion: .contentProcessed { [weak self] _ in
            self?.queue.async { self?.close(reason: reason) }
        })
    }

    /// `close` for callers off the connection's queue.
    func disconnect(reason: String) {
        queue.async { [self] in close(reason: reason) }
    }

    func close(reason: String) {
        if case .closed = state { return }
        // Only an unanswered request is withdrawn: an answer clears the withdrawal, and a denial
        // closes from .refused.
        if case .awaitingApproval = state, let withdraw = withdrawApproval {
            log("pairing cancelled peer=\(peer) reason=\(reason)")
            withdraw()
        }
        withdrawApproval = nil
        stopHandshakeDeadline()
        let wasEstablished: Bool
        if case .established = state { wasEstablished = true } else { wasEstablished = false }
        state = .closed
        log("control closed peer=\(peer) reason=\(reason)")
        nw.cancel()
        if wasEstablished { onDisconnect?() }
        onClose?(self)
    }

    private func handle(_ frame: Data) throws {
        if case .refused = state { return }
        if case .established = state {
            guard var c = cipher else { return }
            let plain = try c.open(frame)
            cipher = c
            onMessage?(try Json.decode(plain))
            return
        }
        let msg = try Json.decode(frame)
        let t = msg["t"] as? String ?? ""
        switch (state, t) {
        case (.fresh, "pair_commit"):
            guard acceptsVersion(msg) else { return }
            // Before any key exchange: a phone the owner did not make room for shows no code.
            guard approver.acceptsPairing else {
                log("pairing denied reason=closed from=\(peerHost)")
                refuse(["t": "pair_closed"], reason: "pairing closed")
                return
            }
            guard let commit = b64(msg["commit"]), commit.count == 32 else { throw WireError.malformed("commit") }
            let priv = Curve25519.KeyAgreement.PrivateKey()
            // Cleaned here, where it arrives: the name reaches the log, the prompt or dialog, and pairings.json.
            let name = PairPrompt.printable(msg["name"] as? String ?? "client").prefix(64)
            state = .pairing(priv: priv, commit: commit, name: String(name))
            sendPlain(["t": "pair_hostkey", "v": Self.version, "hostPub": priv.publicKey.rawRepresentation.base64EncodedString()])

        case let (.pairing(priv, commit, name), "pair_reveal"):
            guard let clientPub = b64(msg["clientPub"]), clientPub.count == 32,
                  Handshake.commitment(clientPub: clientPub) == commit else {
                log("pairing commitment_mismatch peer=\(peer)")
                refuse(["t": "pair_denied"], reason: "commitment mismatch")
                return
            }
            let hostPub = priv.publicKey.rawRepresentation
            let shared = try Handshake.sharedSecret(privateKey: priv, peer: clientPub)
            let pairKey = Handshake.pairKey(shared: shared, hostPub: hostPub, clientPub: clientPub)
            let code = Handshake.sas(hostPub: hostPub, clientPub: clientPub)
            state = .awaitingApproval
            stopHandshakeDeadline()
            log("pairing requested peer=\(peer) name=\(name) code=\(code)")
            withdrawApproval = approver.approve(PairRequest(name: name, code: code, from: peerHost)) { [weak self] outcome in
                self?.queue.async {
                    guard let self, case .awaitingApproval = self.state else { return }
                    self.withdrawApproval = nil
                    self.armHandshakeDeadline()
                    if outcome == .allowed {
                        let clientId = Handshake.randomBytes(16)
                        self.store.add(clientId, Pairing(name: name, pairKey: pairKey, pairedAt: Date()))
                        log("pairing approved name=\(name)")
                        self.state = .awaitingAuthHello
                        self.sendPlain(["t": "pair_ok", "clientId": clientId.base64EncodedString()])
                    } else if outcome == .closed {
                        self.refuse(["t": "pair_closed"], reason: "pairing closed")
                    } else {
                        log("pairing denied name=\(name)")
                        self.refuse(["t": "pair_denied"], reason: "pairing denied")
                    }
                }
            }

        case (.fresh, "auth_hello"), (.awaitingAuthHello, "auth_hello"):
            guard acceptsVersion(msg) else { return }
            guard let clientId = b64(msg["clientId"]), clientId.count == 16,
                  let clientKey = b64(msg["key"]), clientKey.count == 32 else {
                throw WireError.malformed("auth_hello")
            }
            guard let pairing = store.lookup(clientId) else {
                log("auth unknown_client peer=\(peer)")
                refuse(["t": "auth_unknown"], reason: "unknown client")
                return
            }
            let ephemeral = Curve25519.KeyAgreement.PrivateKey()
            let hostKey = ephemeral.publicKey.rawRepresentation
            let transcript = Handshake.transcript(clientId: clientId, clientKey: clientKey, hostKey: hostKey)
            let session = try Handshake.session(
                pairKey: pairing.pairKey,
                shared: Handshake.sharedSecret(privateKey: ephemeral, peer: clientKey),
                transcript: transcript
            )
            state = .authenticating(clientId: clientId, session: session, name: pairing.name)
            sendPlain([
                "t": "auth_challenge",
                "key": hostKey.base64EncodedString(),
                "proof": session.hostProof.base64EncodedString(),
            ])

        case let (.authenticating(id, session, name), "auth_proof"):
            guard let proof = b64(msg["proof"]), Handshake.proofsMatch(proof, session.clientProof) else {
                log("auth bad_proof peer=\(peer)")
                close(reason: "bad proof")
                return
            }
            sessionKey = session.key
            cipher = ControlCipher(sessionKey: sessionKey, isHost: true)
            clientName = name
            clientId = id.base64EncodedString()
            state = .established
            stopHandshakeDeadline()
            log("auth ok peer=\(peer) name=\(name)")
            onEstablished?(self)

        default:
            throw WireError.malformed("unexpected \(t) in \(state)")
        }
    }

    /// Refuses a phone on another protocol version with a message that names both, before any
    /// dialog or key exchange; there is no fallback to an older handshake.
    private func acceptsVersion(_ msg: [String: Any]) -> Bool {
        let v = msg["v"] as? Int
        if v == Self.version { return true }
        log("control version_mismatch peer=\(peer) client=\(v.map(String.init) ?? "-") host=\(Self.version)")
        refuse(["t": "version_mismatch", "v": Self.version], reason: "version mismatch")
        return false
    }

    /// Test hook: a host that claims a later version shows a phone the refusal it would meet then.
    private static let version = ProcessInfo.processInfo.environment["ORIPANE_FAKE_VERSION"].flatMap(Int.init) ?? Handshake.version

    private func b64(_ v: Any?) -> Data? {
        (v as? String).flatMap { Data(base64Encoded: $0) }
    }
}
