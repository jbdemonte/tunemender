import Foundation
import CryptoKit

let args = CommandLine.arguments
guard args.count == 4, let publicKey = Data(base64Encoded: args[1]),
      let signature = Data(base64Encoded: args[2]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey),
      let archive = try? Data(contentsOf: URL(fileURLWithPath: args[3]), options: .mappedIfSafe),
      key.isValidSignature(signature, for: archive) else { exit(1) }
