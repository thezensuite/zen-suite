import CryptoKit
import Foundation

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data((reason + "\n").utf8))
    exit(1)
}

let args = CommandLine.arguments
guard args.count == 4,
      let info = NSDictionary(contentsOfFile: args[1]),
      let value = info["SUPublicEDKey"] as? String,
      let bytes = Data(base64Encoded: value) else { fail("Missing public key") }
let key = try Curve25519.Signing.PublicKey(rawRepresentation: bytes)
let feed = try Data(contentsOf: URL(fileURLWithPath: args[2]))
let dmg = try Data(contentsOf: URL(fileURLWithPath: args[3]), options: .mappedIfSafe)
let marker = Data("<!-- sparkle-signatures:".utf8)
guard let split = feed.range(of: marker, options: .backwards),
      let signature = String(data: feed[split.upperBound...], encoding: .utf8)
else { fail("Missing signed feed footer") }
let fields = signature.components(separatedBy: .newlines)
func field(_ name: String) -> String {
    let matches = fields.filter { $0.hasPrefix(name + ": ") }
    guard matches.count == 1 else { fail("Invalid feed footer") }
    return String(matches[0].dropFirst(name.count + 2))
}
guard let count = Int(field("length")), count == split.lowerBound,
      let sig = Data(base64Encoded: field("edSignature")),
      key.isValidSignature(sig, for: feed.prefix(count)) else { fail("Feed signature mismatch") }
let xml = try XMLDocument(data: feed, options: [.nodeLoadExternalEntitiesNever])
let nodes = try xml.nodes(forXPath: "/rss/channel/item/enclosure")
guard nodes.count == 1, let enclosure = nodes[0] as? XMLElement,
      let text = enclosure.attribute(forName: "sparkle:edSignature")?.stringValue,
      let imageSig = Data(base64Encoded: text),
      key.isValidSignature(imageSig, for: dmg) else { fail("Update signature mismatch") }
print("Verified both Sparkle signatures with the application's public key")
