// Local fixture publisher. No private key is written to disk or reused from a release.
import Foundation
import CryptoKit

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let key = Curve25519.Signing.PrivateKey()
try key.publicKey.rawRepresentation.write(to: root.appendingPathComponent("Zen Plugin Lab.app/Contents/Resources/catalog.pub"))
for build in 1...4 {
    let binary = try Data(contentsOf: root.appendingPathComponent("feed/\(build == 3 ? 2 : build).dylib"))
    let data = try JSONSerialization.data(withJSONObject: [
        "id": "com.thezensuite.AltTabZen", "api": build == 3 ? 99 : 1, "build": build,
        "digest": Data(SHA256.hash(data: binary)).base64EncodedString()
    ])
    let envelope = try JSONSerialization.data(withJSONObject: [
        "payload": data.base64EncodedString(),
        "signature": try key.signature(for: data).base64EncodedString()
    ])
    try envelope.write(to: root.appendingPathComponent("feed/\(build).json"))
}
