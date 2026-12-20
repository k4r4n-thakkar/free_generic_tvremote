import Darwin
import Foundation

enum NetworkInfo {
    static func wifiIPv4Address() -> String? {
        ipv4Addresses().first
    }

    static func ipv4Addresses() -> [String] {
        var addresses: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let interface = current.pointee
            let family = interface.ifa_addr.pointee.sa_family
            if family == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" || name.hasPrefix("en") {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(
                        interface.ifa_addr,
                        socklen_t(interface.ifa_addr.pointee.sa_len),
                        &hostname,
                        socklen_t(hostname.count),
                        nil,
                        0,
                        NI_NUMERICHOST
                    )
                    let ip = String(cString: hostname)
                    if isUsableLANAddress(ip) {
                        if name == "en0" {
                            addresses.insert(ip, at: 0)
                        } else if !addresses.contains(ip) {
                            addresses.append(ip)
                        }
                    }
                }
            }
            pointer = interface.ifa_next
        }
        return addresses
    }

    static func subnetPrefix(from ip: String) -> String? {
        let parts = ip.split(separator: ".")
        guard parts.count == 4 else { return nil }
        return parts.dropLast().joined(separator: ".")
    }

    static func isUsableLANAddress(_ ip: String) -> Bool {
        !ip.hasPrefix("127.") && !ip.hasPrefix("169.254.")
    }

    static func normalizedHost(_ host: String) -> String {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if let percent = trimmed.firstIndex(of: "%") {
            return String(trimmed[..<percent])
        }
        return trimmed
    }

    static func urlHost(_ host: String) -> String {
        let normalized = normalizedHost(host)
        return normalized.contains(":") ? "[\(normalized)]" : normalized
    }
}
