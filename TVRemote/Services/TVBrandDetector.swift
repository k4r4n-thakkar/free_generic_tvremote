import Foundation

enum TVBrandDetector {
    static func identify(host: String) async -> TVDevice? {
        let host = NetworkInfo.normalizedHost(host)
        async let rokuOpen = TVDiscoveryService.isPortOpen(host: host, port: 8060, timeout: 0.6)
        async let samsungOpen8001 = TVDiscoveryService.isPortOpen(host: host, port: 8001, timeout: 0.6)
        async let samsungOpen8002 = TVDiscoveryService.isPortOpen(host: host, port: 8002, timeout: 0.6)
        async let webos = identifyWebOS(host: host)

        let rokuPortOpen = await rokuOpen
        let samsung8001Open = await samsungOpen8001
        let samsung8002Open = await samsungOpen8002
        let samsungPortOpen = samsung8001Open || samsung8002Open
        if rokuPortOpen, let device = await identifyRoku(host: host) {
            return device
        }
        if samsungPortOpen, let device = await identifySamsung(host: host) {
            return device
        }
        return await webos
    }

    static func identifyRoku(host: String) async -> TVDevice? {
        guard let url = URL(string: "http://\(NetworkInfo.urlHost(host)):8060/query/device-info") else { return nil }
        guard let (data, response) = try? await LocalHTTPClient.get(url, timeout: 1.2),
              (200..<300).contains(response.statusCode),
              let xml = String(data: data, encoding: .utf8),
              xml.localizedCaseInsensitiveContains("roku") || xml.contains("<device-info") else {
            return nil
        }
        let name = xmlValue(xml, tag: "user-device-name")
            ?? xmlValue(xml, tag: "friendly-device-name")
            ?? xmlValue(xml, tag: "model-name")
            ?? "Roku TV (\(host))"
        let mac = xmlValue(xml, tag: "wifi-mac") ?? xmlValue(xml, tag: "ethernet-mac")
        return TVDevice(
            id: host,
            name: name,
            host: host,
            brand: .roku,
            macAddress: mac,
            lastSeen: Date()
        )
    }

    static func identifySamsung(host: String) async -> TVDevice? {
        guard let url = URL(string: "http://\(NetworkInfo.urlHost(host)):8001/api/v2/") else { return nil }
        guard let (data, response) = try? await LocalHTTPClient.get(url, timeout: 1.2),
              (200..<300).contains(response.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let device = json["device"] as? [String: Any] ?? json
        let manufacturer = ((device["manufacturer"] as? String) ?? (json["manufacturer"] as? String) ?? "")
        let os = ((device["OS"] as? String) ?? (device["os"] as? String) ?? "")
        let looksLikeSamsung = manufacturer.localizedCaseInsensitiveContains("samsung")
            || os.localizedCaseInsensitiveContains("tizen")
            || device["TokenAuthSupport"] != nil
            || device["modelName"] != nil
        guard looksLikeSamsung else { return nil }
        let name = (device["name"] as? String)
            ?? (json["name"] as? String)
            ?? (device["modelName"] as? String)
            ?? "Samsung TV (\(host))"
        let mac = (device["wifiMac"] as? String) ?? (device["wifiMacAddress"] as? String)
        return TVDevice(
            id: host,
            name: name,
            host: host,
            brand: .samsung,
            macAddress: mac,
            lastSeen: Date()
        )
    }

    static func identifyWebOS(host: String) async -> TVDevice? {
        async let secure = TVDiscoveryService.isPortOpen(host: host, port: 3001, timeout: 0.7)
        async let insecure = TVDiscoveryService.isPortOpen(host: host, port: 3000, timeout: 0.7)
        let (open3001, open3000) = await (secure, insecure)
        guard open3001 || open3000 else { return nil }
        return TVDevice(
            id: host,
            name: "TV (\(host))",
            host: host,
            brand: .lg,
            macAddress: nil,
            lastSeen: Date()
        )
    }

    static func xmlValue(_ xml: String, tag: String) -> String? {
        guard let start = xml.range(of: "<\(tag)>"),
              let end = xml.range(of: "</\(tag)>", range: start.upperBound..<xml.endIndex) else {
            return nil
        }
        let value = String(xml[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
