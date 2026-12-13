// Prints the public key that belongs to a Sparkle private key read from standard input, so CI can check that the
// signing secret matches the key the app ships with (Resources/sparkle-public-key.txt).
// Usage: printf '%s' "$SPARKLE_PRIVATE_KEY" | swift scripts/sparkle-public-key.swift
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let input = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
    .trimmingCharacters(in: .whitespacesAndNewlines)
guard let key = Data(base64Encoded: input) else { fail("The key is not base64.") }
switch key.count {
case 32: // a seed: what `generate_keys -x` exports for keys made with Sparkle 2
    guard let privateKey = try? Curve25519.Signing.PrivateKey(rawRepresentation: key) else { fail("Not an Ed25519 key.") }
    print(privateKey.publicKey.rawRepresentation.base64EncodedString())
case 96: // older exports: the 64-byte private key followed by the public key
    print(key.suffix(32).base64EncodedString())
default:
    fail("Unexpected key length: \(key.count) bytes.")
}
