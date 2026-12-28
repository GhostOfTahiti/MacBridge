import CryptoKit
import Foundation
import LocalAuthentication
import Security

// The installed helper can outlive many releases. Read the build itself, without Bundle's cache.
struct SigningRequest: Equatable {
    let step: SigningStep
    let args: [String]
    let reason: String
    private let contents: [SHA256.Digest]

    init(_ args: [String]) throws {
        guard args.count >= 3, let step = SigningStep(rawValue: args[1]),
              args.count == (step == .create ? 4 : step == .sign ? 5 : 3) else { throw Stop.failed }
        self.step = step; self.args = args
        guard step == .sign else { reason = step.reason; contents = []; return }

        let app = args[4], mac = app + "/Contents/MacOS", executable = mac + "/MacBridge"
        let fm = FileManager.default
        guard app.hasPrefix("/"), app.hasSuffix("/MacBridge.app"), args[3].hasPrefix("/") else { throw Stop.failed }
        for path in [app, app + "/Contents", mac] {
            guard try fm.attributesOfItem(atPath: path)[.type] as? FileAttributeType == .typeDirectory else { throw Stop.failed }
        }
        func file(_ path: String) throws -> Data {
            let attributes = try fm.attributesOfItem(atPath: path)
            guard attributes[.type] as? FileAttributeType == .typeRegular, attributes[.referenceCount] as? Int == 1 else { throw Stop.failed }
            return try Data(contentsOf: URL(fileURLWithPath: path))
        }
        let plist = try file(app + "/Contents/Info.plist"), rights = try file(args[3])
        guard let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == "com.inakhiya.macbridge",
              info["CFBundleName"] as? String == "MacBridge", info["CFBundleDisplayName"] as? String == "MacBridge",
              info["CFBundleExecutable"] as? String == "MacBridge", info["CFBundlePackageType"] as? String == "APPL",
              let version = info["CFBundleShortVersionString"] as? String, info["CFBundleVersion"] as? String == version,
              version.utf8.count <= 32, version.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) != nil,
              try PropertyListSerialization.propertyList(from: rights, format: nil) as? [String: Bool] == ["com.apple.security.automation.apple-events": true],
              fm.isExecutableFile(atPath: executable) else { throw Stop.failed }
        let binary = try file(executable)
        guard let architectures = CFBundleCopyExecutableArchitecturesForURL(URL(fileURLWithPath: executable) as CFURL) as? [Int],
              architectures.contains(Int(kCFBundleExecutableArchitectureARM64)) else { throw Stop.failed }
        reason = "\(step.reason) \(version)"
        contents = [plist, rights, binary].map { SHA256.hash(data: $0) }
    }
}

// The local builder has no provisioning profile. Store only ciphertext in
// the file Keychain. The Secure Enclave enforces owner presence on every unwrap.
struct Envelope: Codable {
    let key, peer, box: Data
    static func secret(_ shared: SharedSecret) -> SymmetricKey {
        shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data("MacBridge signing".utf8), sharedInfo: Data(), outputByteCount: 32)
    }
    init(_ password: Data, _ context: LAContext) throws {
        try requireApproval(context)
        guard let acl = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                       [.privateKeyUsage, .biometryAny], nil) else { throw Stop.failed }
        let owner = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: acl, authenticationContext: context)
        let sender = P256.KeyAgreement.PrivateKey()
        key = owner.dataRepresentation
        peer = sender.publicKey.x963Representation
        let shared = try sender.sharedSecretFromKeyAgreement(with: owner.publicKey)
        guard let sealed = try AES.GCM.seal(password, using: Self.secret(shared)).combined else { throw Stop.failed }
        box = sealed
    }
    func open(_ context: LAContext) throws -> Data {
        try requireApproval(context)
        let owner = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: key, authenticationContext: context)
        let shared = try owner.sharedSecretFromKeyAgreement(with: .init(x963Representation: peer))
        return try AES.GCM.open(.init(combined: box), using: Self.secret(shared))
    }
}

enum Stop: Error { case failed }
private func requireApproval(_ context: LAContext) throws {
    guard context.interactionNotAllowed, !Task.isCancelled else { throw Stop.failed }
}
func check(_ result: OSStatus) throws {
    guard result == errSecSuccess else { throw Stop.failed }
}

func storedEnvelope(storing value: @autoclosure () throws -> Data?, read: () -> (OSStatus, Data?),
                    add: (Data) throws -> OSStatus) throws -> Data {
    var (status, data) = read()
    if status == errSecItemNotFound, let new = try value() {
        let added = try add(new)
        if added != errSecDuplicateItem { try check(added) }
        (status, data) = read()
    }
    try check(status)
    guard let data else { throw Stop.failed }
    return data
}

private func password(_ folder: String, _ context: LAContext, storing value: Data? = nil) throws -> Data {
    try requireApproval(context)
    // The default keychain can change. Read and add only in the user's login keychain.
    let library = try FileManager.default.url(for: .libraryDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
    let path = library.appendingPathComponent("Keychains/login.keychain-db").path
    guard try FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType == .typeRegular else { throw Stop.failed }
    var ref: SecKeychain?, status: SecKeychainStatus = 0
    try check(SecKeychainOpen(path, &ref))
    guard let login = ref else { throw Stop.failed }
    try check(SecKeychainGetStatus(login, &status))
    guard status & kSecUnlockStateStatus != 0 else { throw Stop.failed }
    // Leave any interrupted command-line migration untouched. Only a verified
    // original password can establish the card's separate, biometric-only envelope.
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "MacBridge signing card", kSecAttrAccount as String: folder,
        kSecUseAuthenticationContext as String: context]
    let data = try storedEnvelope(storing: try value.map { try JSONEncoder().encode(Envelope($0, context)) }, read: {
        var lookup = query, result: CFTypeRef?
        lookup[kSecMatchSearchList as String] = [login]
        lookup[kSecReturnData as String] = true
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        return (status, result as? Data)
    }, add: { encrypted in
        try requireApproval(context)
        var item = query
        item[kSecUseKeychain as String] = login
        item[kSecValueData as String] = encrypted
        return SecItemAdd(item as CFDictionary, nil)
    })
    let recovered = try JSONDecoder().decode(Envelope.self, from: data).open(context)
    if let value, recovered != value { throw Stop.failed }
    return recovered
}

// A failed original unlock or relock must never leave an unusable envelope behind.
func verifiedMigration(_ original: Data, storing: Bool, verify: (Data) throws -> Void,
                       recover: (Data?) throws -> Data) throws {
    try verify(original)
    let recovered = try recover(storing ? original : nil)
    guard recovered == original else { throw Stop.failed }
    try verify(recovered)
}

// Require exactly one current MacBridge identity in the intended keychain.
private func signingIdentity(_ key: SecKeychain, _ context: LAContext) throws -> String {
    try requireApproval(context)
    let query: [String: Any] = [kSecClass as String: kSecClassIdentity, kSecMatchSearchList as String: [key],
        kSecUseAuthenticationContext as String: context, kSecReturnRef as String: true, kSecAttrCanSign as String: true,
        kSecMatchLimit as String: kSecMatchLimitAll, kSecMatchValidOnDate as String: Date()]
    var result: CFTypeRef?, certificate: SecCertificate?, name: CFString?
    try check(SecItemCopyMatching(query as CFDictionary, &result))
    guard let matches = result as? [SecIdentity], matches.count == 1 else { throw Stop.failed }
    try check(SecIdentityCopyCertificate(matches[0], &certificate))
    guard let certificate else { throw Stop.failed }
    try check(SecCertificateCopyCommonName(certificate, &name))
    guard name as String? == "MacBridge" else { throw Stop.failed }
    // codesign uses the 40-digit certificate identifier for exact selection, avoiding partial names.
    return Insecure.SHA1.hash(data: SecCertificateCopyData(certificate) as Data).map { String(format: "%02x", $0) }.joined()
}

private func run(_ tool: String, _ args: [String], input: Data? = nil, context: LAContext) throws {
    try requireApproval(context)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/" + tool)
    p.arguments = args
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = FileHandle.nullDevice
    let pipe = Pipe()
    if input != nil {
        p.standardInput = pipe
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

func signWithApproval(_ context: LAContext, _ request: SigningRequest) throws {
    try requireApproval(context)
    guard try SigningRequest(CommandLine.arguments) == request else { throw Stop.failed }
    try check(SecKeychainSetUserInteractionAllowed(false))
    var interactive: DarwinBoolean = true
    try check(SecKeychainGetUserInteractionAllowed(&interactive))
    guard !interactive.boolValue, context.interactionNotAllowed else { throw Stop.failed }
    let args = request.args
    guard FileManager.default.changeCurrentDirectoryPath(args[2]) else { throw Stop.failed }
    let folder = FileManager.default.currentDirectoryPath
    let path = folder + "/signing.keychain-db"
    let legacy = URL(fileURLWithPath: folder + "/pass")
    let files = try FileManager.default.contentsOfDirectory(atPath: folder)
    var ref: SecKeychain?
    if request.step == .create {
        guard !files.contains("pass"), !files.contains("signing.keychain-db") else { throw Stop.failed }
        let fresh = SymmetricKey(size: .bits256).withUnsafeBytes { Data(Data($0).base64EncodedString().utf8) }
        let pass = try password(folder, context, storing: fresh)
        try requireApproval(context)
        try check(pass.withUnsafeBytes { SecKeychainCreate(path, UInt32($0.count), $0.baseAddress, false, nil, &ref) })
        guard let key = ref else { throw Stop.failed }
        defer { SecKeychainLock(key) }
        try run("security", ["import", args[3], "-k", path, "-P", "", "-T", "/usr/bin/codesign"], context: context)
        // security has no file-descriptor option for partition lists. Never put the password in argv.
        var line = Data("set-key-partition-list -S apple-tool:,apple:,codesign: -s -k ".utf8)
        line.append(pass)
        line.append(Data(" ./signing.keychain-db\n".utf8))
        try run("security", ["-i"], input: line, context: context)
        _ = try signingIdentity(key, context)
        try check(SecKeychainLock(key))
        return
    }
    guard files.contains("signing.keychain-db"),
          try FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType == .typeRegular else { throw Stop.failed }
    try check(SecKeychainOpen(path, &ref))
    guard let key = ref else { throw Stop.failed }
    func unlock(_ bytes: Data) throws {
        try requireApproval(context)
        try check(SecKeychainLock(key))
        try check(bytes.withUnsafeBytes { SecKeychainUnlock(key, UInt32($0.count), $0.baseAddress, true) })
    }
    defer { SecKeychainLock(key) }
    switch request.step {
    case .migrate, .finish:
        let attributes = try FileManager.default.attributesOfItem(atPath: legacy.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular, attributes[.size] as? Int == 48,
              attributes[.referenceCount] as? Int == 1 else { throw Stop.failed }
        let old = try Data(contentsOf: legacy)
        guard old.count == 48 else { throw Stop.failed }
        try verifiedMigration(old, storing: request.step == .migrate, verify: { bytes in
            try unlock(bytes)
            _ = try signingIdentity(key, context)
            try check(SecKeychainLock(key))
        }, recover: { try password(folder, context, storing: $0) })
        if request.step == .finish {
            try requireApproval(context)
            guard try Data(contentsOf: legacy) == old else { throw Stop.failed }
            try FileManager.default.removeItem(at: legacy)
        }
    case .sign:
        guard !files.contains("pass") else { throw Stop.failed }
        let pass = try password(folder, context)
        try unlock(pass)
        let identity = try signingIdentity(key, context)
        guard try SigningRequest(args) == request else { throw Stop.failed }
        try run("codesign", ["--force", "--options", "runtime", "--timestamp=none", "--keychain", path,
                             "--sign", identity, "--entitlements", args[3], args[4]], context: context)
        try check(SecKeychainLock(key))
    case .create: throw Stop.failed
    }
}
