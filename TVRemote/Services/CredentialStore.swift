import Foundation

final class CredentialStore {
    static let shared = CredentialStore()

    private let defaults = UserDefaults.standard
    private let keysKey = "tvremote.clientKeys"
    private let devicesKey = "tvremote.savedDevices"

    func clientKey(for host: String) -> String? {
        keys()[host]
    }

    func saveClientKey(_ key: String, for host: String) {
        var all = keys()
        all[host] = key
        defaults.set(all, forKey: keysKey)
    }

    func clearClientKey(for host: String) {
        var all = keys()
        all.removeValue(forKey: host)
        defaults.set(all, forKey: keysKey)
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

    private func keys() -> [String: String] {
        defaults.dictionary(forKey: keysKey) as? [String: String] ?? [:]
    }
}
