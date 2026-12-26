import Foundation

final class CredentialStore {
    static let shared = CredentialStore()

    private let defaults = UserDefaults.standard
    private let devicesKey = "tvremote.savedDevices"
    private let lastHostKey = "tvremote.lastHost"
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

    func lastHost() -> String? {
        let host = defaults.string(forKey: lastHostKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return host.isEmpty ? nil : host
    }

    func saveLastHost(_ host: String) {
        let normalized = NetworkInfo.normalizedHost(host)
        guard !normalized.isEmpty, normalized != "demo" else { return }
        defaults.set(normalized, forKey: lastHostKey)
    }

    func clearLastHost(ifMatching host: String? = nil) {
        if let host, lastHost() != NetworkInfo.normalizedHost(host) {
            return
        }
        defaults.removeObject(forKey: lastHostKey)
    }

    private func migrateLegacyKeysIfNeeded() {
        guard let legacy = defaults.dictionary(forKey: legacyKeysKey) as? [String: String] else { return }
        for (host, key) in legacy {
            KeychainStore.set(key, for: host)
        }
        defaults.removeObject(forKey: legacyKeysKey)
    }
}
