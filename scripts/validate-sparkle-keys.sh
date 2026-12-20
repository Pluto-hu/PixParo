#!/usr/bin/env bash
# Output the normalized public key only after verifying it matches the private key.
set -euo pipefail
/usr/bin/env swift - <<'SWIFT'
import CryptoKit
import Foundation
let env = ProcessInfo.processInfo.environment
let publicText = (env["SPARKLE_PUBLIC_ED_KEY"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
let privateText = (env["SPARKLE_PRIVATE_KEY"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}
guard let publicData = Data(base64Encoded: publicText), publicData.count == 32 else {
    fail("SPARKLE_PUBLIC_ED_KEY must be a Base64-encoded Sparkle public key")
}
guard let privateData = Data(base64Encoded: privateText),
      let privateKey = try? Curve25519.Signing.PrivateKey(rawRepresentation: privateData) else {
    fail("SPARKLE_PRIVATE_KEY must be a Base64-encoded Sparkle private key")
}
guard privateKey.publicKey.rawRepresentation == publicData else {
    fail("Sparkle public and private keys do not match")
}
print(publicData.base64EncodedString())
SWIFT
