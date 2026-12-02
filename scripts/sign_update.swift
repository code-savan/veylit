// Update signing for Veylit's built-in updater (src/Updater.swift).
//   swift scripts/sign_update.swift keygen        → makes ~/.veylit/update-signing-key, prints the public key
//   swift scripts/sign_update.swift sign FILE     → prints the base64 Ed25519 signature of FILE
//   swift scripts/sign_update.swift public        → prints the public key
// Keep the private key safe and backed up: if it's lost, existing installs
// can't verify future updates and people must update by hand once.
import Foundation
import CryptoKit

let keyURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".veylit/update-signing-key")
func load() -> Curve25519.Signing.PrivateKey {
    guard let text = try? String(contentsOf: keyURL, encoding: .utf8), let data = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data) else {
        FileHandle.standardError.write("No signing key at \(keyURL.path). Run: swift scripts/sign_update.swift keygen\n".data(using: .utf8)!); exit(1)
    }
    return key
}
let args = CommandLine.arguments.dropFirst()
switch args.first {
case "keygen":
    guard !FileManager.default.fileExists(atPath: keyURL.path) else { print("Key already exists; not overwriting. Public key:"); print(load().publicKey.rawRepresentation.base64EncodedString()); exit(0) }
    try FileManager.default.createDirectory(at: keyURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let key = Curve25519.Signing.PrivateKey()
    try key.rawRepresentation.base64EncodedString().write(to: keyURL, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "public":
    print(load().publicKey.rawRepresentation.base64EncodedString())
case "sign":
    guard let path = args.dropFirst().first, let data = FileManager.default.contents(atPath: path) else { print("usage: sign FILE"); exit(1) }
    print(try load().signature(for: data).base64EncodedString())
default:
    print("usage: keygen | public | sign FILE")
}
