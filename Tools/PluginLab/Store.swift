import CryptoKit
import Foundation
import Security

enum Failure: String, Error {
    case arguments, transport, signature, incompatible, downgrade, digest, codeSignature
    case entry, module, permissionMismatch, target, missing
}

struct Manifest: Decodable {
    let id: String
    let api: Int
    let build: Int
    let digest: Data
}

private struct Envelope: Decodable {
    let payload: Data
    let signature: Data
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct Store {
    let root: URL
    let publicKey: Curve25519.Signing.PublicKey
    let team: String

    init() throws {
        root = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Installed")
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "pub"),
              let signer = Bundle.main.infoDictionary?["LabTeam"] as? String,
              signer.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil else { throw Failure.signature }
        team = signer
        publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: Data(contentsOf: url))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    func manifest(_ raw: Data) throws -> Manifest {
        let envelope = try JSONDecoder().decode(Envelope.self, from: raw)
        guard publicKey.isValidSignature(envelope.signature, for: envelope.payload) else { throw Failure.signature }
        let entry = try JSONDecoder().decode(Manifest.self, from: envelope.payload)
        guard entry.id == "com.thezensuite.AltTabZen", entry.api == 1, entry.build > 0 else {
            throw Failure.incompatible
        }
        return entry
    }

    func receipt(_ name: String) throws -> Data? {
        let url = root.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    func binary(_ entry: Manifest) -> URL {
        root.appendingPathComponent("AltTabZen-\(entry.build).dylib")
    }

    func validate(_ url: URL, _ entry: Manifest) throws {
        let data = try Data(contentsOf: url)
        guard Data(SHA256.hash(data: data)) == entry.digest else { throw Failure.digest }
        var code: SecStaticCode?
        var rule: SecRequirement?
        let flags = SecCSFlags(rawValue: 0)
        let requirement = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\" and identifier \"com.thezensuite.PluginLab.AltTabZen\""
        guard SecStaticCodeCreateWithPath(url as CFURL, flags, &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(requirement as CFString, flags, &rule) == errSecSuccess,
              let rule, SecStaticCodeCheckValidity(code, flags, rule) == errSecSuccess else {
            throw Failure.codeSignature
        }
    }

    func download(port: UInt16) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 12
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        func fetch(_ path: String, limit: Int) async throws -> Data {
            let url = URL(string: "http://127.0.0.1:\(port)/" + path)!
            let (stream, response) = try await session.bytes(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  response.expectedContentLength <= limit else { throw Failure.transport }
            var bytes = Data()
            for try await byte in stream {
                guard bytes.count < limit else { throw Failure.transport }
                bytes.append(byte)
            }
            return bytes
        }
        let raw = try await fetch("catalog.json", limit: 4096)
        let entry = try manifest(raw)
        for name in ["current", "pending"] {
            if let saved = try receipt(name), try manifest(saved).build >= entry.build {
                throw Failure.downgrade
            }
        }
        let bytes = try await fetch("\(entry.build).dylib", limit: 8 * 1024 * 1024)
        let staging = root.appendingPathComponent(UUID().uuidString)
        try bytes.write(to: staging, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: staging) }
        try validate(staging, entry)
        let destination = binary(entry)
        // Only a newer (never the active) version reaches this point. A previous
        // candidate might have failed revalidation. Replace it atomically on retry.
        guard rename(staging.path, destination.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        try raw.write(to: root.appendingPathComponent("pending"), options: .atomic)
        print("verified download build=\(entry.build) bytes=\(bytes.count) signature=ok team=ok")
    }
}
