import CryptoKit
import Foundation
import LocalAuthentication
import Security

// The command-line builder has no provisioning profile. Store only ciphertext in
// the file Keychain. The Secure Enclave enforces owner presence on every unwrap.
struct Envelope: Codable {
    let key, peer, box: Data
    static func secret(_ shared: SharedSecret) -> SymmetricKey {
        shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data("MacBridge signing".utf8), sharedInfo: Data(), outputByteCount: 32)
    }
    init(_ password: Data) throws {
        guard let acl = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                       [.privateKeyUsage, .userPresence], nil) else { throw Stop.failed }
        let owner = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: acl)
        let sender = P256.KeyAgreement.PrivateKey()
        key = owner.dataRepresentation
        peer = sender.publicKey.x963Representation
        let shared = try sender.sharedSecretFromKeyAgreement(with: owner.publicKey)
        guard let sealed = try AES.GCM.seal(password, using: Self.secret(shared)).combined else { throw Stop.failed }
        box = sealed
    }
    func open() throws -> Data {
        let context = LAContext()
        context.localizedReason = "Unlock the MacBridge signing identity"
        defer { context.invalidate() }
        let owner = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: key, authenticationContext: context)
        let shared = try owner.sharedSecretFromKeyAgreement(with: .init(x963Representation: peer))
        return try AES.GCM.open(.init(combined: box), using: Self.secret(shared))
    }
}

enum Stop: Error { case failed }
func check(_ result: OSStatus) throws {
    guard result == errSecSuccess else { throw Stop.failed }
}

func password(_ folder: String, storing value: Data? = nil) throws -> Data {
    var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "MacBridge signing", kSecAttrAccount as String: folder]
    if let value {
        var item = query
        item[kSecValueData as String] = try JSONEncoder().encode(Envelope(value))
        let result = SecItemAdd(item as CFDictionary, nil)
        // Interrupted migration can resume, but never replace an existing item.
        if result != errSecDuplicateItem { try check(result) }
    }
    query[kSecReturnData as String] = true
    var result: CFTypeRef?
    try check(SecItemCopyMatching(query as CFDictionary, &result))
    guard let data = result as? Data else { throw Stop.failed }
    let recovered = try JSONDecoder().decode(Envelope.self, from: data).open()
    if let value, recovered != value { throw Stop.failed }
    return recovered
}

func run(_ tool: String, _ args: [String], input: Data? = nil) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/" + tool)
    p.arguments = args
    let pipe = Pipe()
    if input != nil {
        p.standardInput = pipe
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
    }
    try p.run()
    if let input {
        try pipe.fileHandleForWriting.write(contentsOf: input)
        try pipe.fileHandleForWriting.close()
    }
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { throw Stop.failed }
}

func perform() throws {
    let args = CommandLine.arguments
    guard args.count >= 3, FileManager.default.changeCurrentDirectoryPath(args[2]) else { throw Stop.failed }
    let folder = FileManager.default.currentDirectoryPath
    let path = folder + "/signing.keychain-db"
    let legacy = URL(fileURLWithPath: folder + "/pass")
    let files = try FileManager.default.contentsOfDirectory(atPath: folder)
    var ref: SecKeychain?
    if args[1] == "create" {
        guard args.count == 4, !files.contains("pass"), !files.contains("signing.keychain-db") else { throw Stop.failed }
        let fresh = SymmetricKey(size: .bits256).withUnsafeBytes { Data(Data($0).base64EncodedString().utf8) }
        let pass = try password(folder, storing: fresh)
        try check(pass.withUnsafeBytes { SecKeychainCreate(path, UInt32($0.count), $0.baseAddress, false, nil, &ref) })
        guard let key = ref else { throw Stop.failed }
        defer { SecKeychainLock(key) }
        try run("security", ["import", args[3], "-k", path, "-P", "", "-T", "/usr/bin/codesign"])
        // security has no file-descriptor option for partition lists. Never put the password in argv.
        var line = Data("set-key-partition-list -S apple-tool:,apple:,codesign: -s -k ".utf8)
        line.append(pass)
        line.append(Data(" ./signing.keychain-db\n".utf8))
        try run("security", ["-i"], input: line)
        try check(SecKeychainLock(key))
        return
    }
    guard files.contains("signing.keychain-db") else { throw Stop.failed }
    try check(SecKeychainOpen(path, &ref))
    guard let key = ref else { throw Stop.failed }
    func unlock(_ bytes: Data) throws {
        try check(SecKeychainLock(key))
        try check(bytes.withUnsafeBytes { SecKeychainUnlock(key, UInt32($0.count), $0.baseAddress, true) })
    }
    defer { SecKeychainLock(key) }
    let pass: Data
    switch args[1] {
    case "migrate", "finish-migration":
        let attributes = try FileManager.default.attributesOfItem(atPath: legacy.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular, attributes[.size] as? Int == 48,
              attributes[.referenceCount] as? Int == 1 else { throw Stop.failed }
        let old = try Data(contentsOf: legacy)
        pass = try password(folder, storing: args[1] == "migrate" ? old : nil)
        guard pass == old else { throw Stop.failed }
    case "sign":
        guard args.count == 5, !files.contains("pass") else { throw Stop.failed }
        pass = try password(folder)
    default: throw Stop.failed
    }
    try unlock(pass)
    if args[1] == "sign" {
        try run("codesign", ["--force", "--options", "runtime", "--timestamp=none", "--keychain", path,
                             "--sign", "MacBridge", "--entitlements", args[3], args[4]])
    }
    try check(SecKeychainLock(key))
    if args[1] == "finish-migration" {
        guard try Data(contentsOf: legacy) == pass else { throw Stop.failed }
        try FileManager.default.removeItem(at: legacy)
    }
}

do { try perform() } catch {
    fputs("Signing stopped. Check the identity, owner approval and migration steps in docs/releasing.md.\n", stderr)
    exit(1)
}
