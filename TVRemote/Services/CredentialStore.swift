import Foundation

final class CredentialStore {
    static let shared = CredentialStore()

    private let defaults = UserDefaults.standard
    private let devicesKey = "tvremote.savedDevices"
    private let legacyKeysKey = "tvremote.clientKeys"

    init() {
        migrateLegacyKeysIfNeeded()
    }

    func clientKey(for host: String) -> String? {
        KeychainStore.string(for: host)
    }

    func saveClientKey(_ key: String, for host: String) {
        KeychainStore.set(key, for: host)
    }

    func clearClientKey(for host: String) {
        KeychainStore.delete(host)
    }

    func savedDevices() -> [TVDevice] {
        guard let data = defaults.data(forKey: devicesKey) else { return [] }
        return (try? JSONDecoder().decode([TVDevice].self, from: data)) ?? []
    }

    func saveDevices(_ devices: [TVDevice]) {
        let persistable = devices.filter { !$0.isDemo }
        if let data = try? JSONEncoder().encode(persistable) {
            defaults.set(data, forKey: devicesKey)
        }
    }

    private func migrateLegacyKeysIfNeeded() {
        guard let legacy = defaults.dictionary(forKey: legacyKeysKey) as? [String: String] else { return }
        for (host, key) in legacy {
            KeychainStore.set(key, for: host)
        }
        defaults.removeObject(forKey: legacyKeysKey)
    }
}
