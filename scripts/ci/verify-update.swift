import CryptoKit
import Foundation

// Verify against the public key shipped in the app, independently of the signing tool.
let args = CommandLine.arguments
guard args.count == 4,
      let keyBytes = Data(base64Encoded: args[1]),
      let signature = Data(base64Encoded: args[2]) else { exit(1) }
let key = try Curve25519.Signing.PublicKey(rawRepresentation: keyBytes)
let dmg = try Data(contentsOf: URL(fileURLWithPath: args[3]), options: .mappedIfSafe)
guard key.isValidSignature(signature, for: dmg) else { exit(1) }
