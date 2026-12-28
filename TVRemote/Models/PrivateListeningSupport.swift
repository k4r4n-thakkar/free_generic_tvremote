import Foundation

enum PrivateListeningSupport: Equatable {
    case available
    case unavailable(String)

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    var message: String {
        switch self {
        case .available:
            return "Play the TV sound on this phone. The TV speakers mute while you listen."
        case .unavailable(let message):
            return message
        }
    }

    static func unsupportedBrandMessage(for brand: TVBrand) -> String {
        switch brand {
        case .lg:
            return "This webOS TV sends private audio only to the LG ThinQ app. LG does not publish that audio stream, so this remote cannot play the TV sound."
        case .samsung:
            return "Samsung TVs do not offer a local audio stream this remote can play. Private listening is available on supported Roku TVs."
        case .roku:
            return "This Roku does not report private listening support."
        case .demo, .generic:
            return "Private listening is available on supported Roku TVs."
        }
    }
}
