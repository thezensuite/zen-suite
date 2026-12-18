import CryptoKit
import Foundation

// The plaintext only crosses an anonymous pipe to the isolated signing process.
let env = ProcessInfo.processInfo.environment
do {
    guard isatty(STDOUT_FILENO) == 0,
          let key = Data(base64Encoded: env["ZEN_APPLE_RELEASE_KEY_V1"] ?? ""), key.count == 32,
          let payload = Data(base64Encoded: env["ZEN_APPLE_ENVELOPE_V1"] ?? "") else { exit(1) }
    let data = try AES.GCM.open(AES.GCM.SealedBox(combined: payload),
                                using: SymmetricKey(data: key),
                                authenticating: Data("com.thezensuite.release.apple.v1".utf8))
    FileHandle.standardOutput.write(data)
} catch { exit(1) }
