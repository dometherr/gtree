import Foundation
import Security

struct HostingCredential: Codable, Sendable {
    let account: HostingAccount
    let clientID: String
    let accessToken: String
    let refreshToken: String?
    let expiresAt: Date?
}

protocol HostingCredentialStore: Sendable {
    func checkAvailability() throws
    func load(_ account: HostingAccount) throws -> HostingCredential?
    func save(_ credential: HostingCredential) throws
    func remove(_ account: HostingAccount) throws
    func accounts() throws -> [HostingAccount]
}

extension HostingCredentialStore {
    func checkAvailability() throws {}
}

/// The macOS login Keychain encrypts items and gives the creating app the default ACL.
/// This also supports the development build, whose ad-hoc signature has no provisioned
/// data-protection Keychain access group. A changed signature may require macOS consent.
struct KeychainHostingCredentialStore: HostingCredentialStore {
    private let service = "dev.gtree.workspace.hosting.v1"

    private func query(_ account: HostingAccount? = nil) -> [String: Any] {
        var result: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecUseDataProtectionKeychain as String: false,
            kSecAttrSynchronizable as String: false
        ]
        if let account { result[kSecAttrAccount as String] = account.id }
        return result
    }

    func checkAvailability() throws {
        // Verify that the current app can create and remove a protected item before
        // requesting credentials. No real token or account data participates in this probe.
        let probe = HostingAccount(provider: .github, userID: "probe-\(UUID().uuidString)", username: "Keychain probe")
        var item = query(probe)
        item[kSecValueData as String] = Data([0])
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess,
              SecItemDelete(query(probe) as CFDictionary) == errSecSuccess else { throw HostingFailure.storageUnavailable }
    }

    func load(_ account: HostingAccount) throws -> HostingCredential? {
        var search = query(account)
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        search[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data,
              let credential = try? JSONDecoder().decode(HostingCredential.self, from: data), credential.account.id == account.id else {
            throw HostingFailure.storageUnavailable
        }
        return credential
    }

    func save(_ credential: HostingCredential) throws {
        guard let data = try? JSONEncoder().encode(credential) else { throw HostingFailure.storageUnavailable }
        let search = query(credential.account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrLabel as String: "Gtree · \(credential.account.provider.title)",
            // The account name is display metadata, never token data.
            kSecAttrGeneric as String: Data(credential.account.username.utf8)
        ]
        let updated = SecItemUpdate(search as CFDictionary, attributes as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw HostingFailure.storageUnavailable }
        let item = search.merging(attributes) { _, value in value }
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw HostingFailure.storageUnavailable }
    }

    func remove(_ account: HostingAccount) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw HostingFailure.storageUnavailable }
    }

    func accounts() throws -> [HostingAccount] {
        var search = query()
        search[kSecMatchLimit as String] = kSecMatchLimitAll
        // The file-based Keychain rejects a match-all password data query.
        // Enumerate Gtree-owned metadata without requesting password data.
        search[kSecReturnAttributes as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &value)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let entries = value as? [[String: Any]] else { throw HostingFailure.storageUnavailable }
        var accounts: [String: HostingAccount] = [:]
        for entry in entries {
            guard let id = entry[kSecAttrAccount as String] as? String, accounts[id] == nil else { continue }
            let parts = id.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, let provider = HostingProvider(rawValue: String(parts[0])),
                  let userID = Int64(parts[1]), userID > 0 else { continue }
            if let metadata = entry[kSecAttrGeneric as String] as? Data,
               let username = String(data: metadata, encoding: .utf8), !username.isEmpty {
                accounts[id] = HostingAccount(provider: provider, userID: String(userID), username: username)
            } else {
                // An older credential has no display metadata. Read only that
                // account's item; its metadata is added when the token is next saved.
                let identity = HostingAccount(provider: provider, userID: String(userID), username: "")
                accounts[id] = try load(identity)?.account
            }
        }
        return accounts.values.sorted { ($0.provider.rawValue, $0.username) < ($1.provider.rawValue, $1.username) }
    }
}
