import Foundation

struct TVDevice: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var host: String
    var brand: TVBrand
    var macAddress: String?
    var lastSeen: Date

    static func demo() -> TVDevice {
        TVDevice(
            id: "demo-living-room",
            name: "Demo Living Room TV",
            host: "demo",
            brand: .demo,
            macAddress: nil,
            lastSeen: Date()
        )
    }

    var isDemo: Bool { brand == .demo }
}
