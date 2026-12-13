import CryptoKit
import Foundation

public enum Direction: UInt8 {
    case controlToClient = 0x01
    case controlToHost = 0x02
    case mediaToClient = 0x03
    case mediaToHost = 0x04
}

public struct SessionCipher {
    private let key: SymmetricKey

    public init(key: Data) { self.key = SymmetricKey(data: key) }

    public static func nonce(_ dir: Direction, _ counter: UInt64) -> Data {
        var w = ByteWriter(capacity: 12)
        w.u8(dir.rawValue)
        w.bytes([0, 0, 0])
        w.u64(counter)
        return w.data
    }

    public func seal(_ plaintext: Data, dir: Direction, counter: UInt64, aad: Data = Data()) throws -> Data {
        let nonce = try AES.GCM.Nonce(data: Self.nonce(dir, counter))
        let box = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: aad)
        return box.ciphertext + box.tag
    }

    public func open(_ sealed: Data, dir: Direction, counter: UInt64, aad: Data = Data()) throws -> Data {
        guard sealed.count >= 16 else { throw WireError.truncated }
        let split = sealed.endIndex - 16
        do {
            let box = try AES.GCM.SealedBox(
                nonce: AES.GCM.Nonce(data: Self.nonce(dir, counter)),
                ciphertext: sealed[sealed.startIndex..<split],
                tag: sealed[split..<sealed.endIndex]
            )
            return try AES.GCM.open(box, using: key, authenticating: aad)
        } catch {
            throw WireError.authentication
        }
    }
}

public enum Handshake {
    public static func commitment(clientPub: Data) -> Data {
        Data(SHA256.hash(data: clientPub))
    }

    public static func sas(hostPub: Data, clientPub: Data) -> String {
        let digest = Data(SHA256.hash(data: Data("oripane-sas".utf8) + hostPub + clientPub))
        let v = digest.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return String(format: "%06u", v % 1_000_000)
    }

    public static func sharedSecret(privateKey: Curve25519.KeyAgreement.PrivateKey, peer: Data) throws -> Data {
        let pub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peer)
        let secret = try privateKey.sharedSecretFromKeyAgreement(with: pub)
        return secret.withUnsafeBytes { Data($0) }
    }

    public static func pairKey(shared: Data, hostPub: Data, clientPub: Data) -> Data {
        hkdf(ikm: shared, salt: hostPub + clientPub, info: "oripane-pair")
    }

    /// The protocol version, carried as `v` in `pair_commit`, `pair_hostkey` and `auth_hello`
    /// and named in the transcript, so that a session cannot be talked down to another version.
    public static let version = 2

    /// `"oripane v2" ‖ clientId(16) ‖ clientKey(32) ‖ hostKey(32)`. Fixed width, so no two
    /// different handshakes give the same bytes; the host id is not in it because a newly paired
    /// phone first learns it in `auth_ok`.
    public static func transcript(clientId: Data, clientKey: Data, hostKey: Data) -> Data {
        Data("oripane v\(version)".utf8) + clientId + clientKey + hostKey
    }

    /// Everything one session derives from the pairing key and the ephemeral exchange.
    public struct Session: Equatable {
        public let hostProof: Data
        public let clientProof: Data
        public let key: Data
    }

    /// The pairing key salts the ephemeral Diffie-Hellman output, so the session key needs both:
    /// the pairing key alone, with everything sent in the clear, does not give it.
    public static func session(pairKey: Data, shared: Data, transcript: Data) throws -> Session {
        // A peer's low-order key makes the exchange contribute nothing.
        guard shared.count == 32, shared.contains(where: { $0 != 0 }) else { throw WireError.malformed("ephemeral key") }
        let prk = HKDF<SHA256>.extract(inputKeyMaterial: SymmetricKey(data: shared), salt: pairKey)
        func expand(_ label: String) -> Data {
            HKDF<SHA256>.expand(pseudoRandomKey: prk, info: transcript + Data(label.utf8), outputByteCount: 32)
                .withUnsafeBytes { Data($0) }
        }
        return Session(hostProof: expand("host"), clientProof: expand("client"), key: expand("session"))
    }

    /// Constant time in the content, so a wrong proof does not reveal how much of it was right.
    public static func proofsMatch(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    public static func randomBytes(_ n: Int) -> Data {
        var g = SystemRandomNumberGenerator()
        return Data((0..<n).map { _ in UInt8.random(in: 0...255, using: &g) })
    }

    static func hkdf(ikm: Data, salt: Data, info: String) -> Data {
        let key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: ikm),
            salt: salt,
            info: Data(info.utf8),
            outputByteCount: 32
        )
        return key.withUnsafeBytes { Data($0) }
    }
}
