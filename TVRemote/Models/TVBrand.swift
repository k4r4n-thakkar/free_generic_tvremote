import Foundation

enum TVBrand: String, Codable, CaseIterable, Identifiable {
    case lg
    case samsung
    case roku
    case demo
    case generic

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .lg: return "webOS TV"
        case .samsung: return "Samsung TV"
        case .roku: return "Roku TV"
        case .demo: return "Demo TV"
        case .generic: return "Generic"
        }
    }

    var symbolName: String {
        switch self {
        case .lg: return "tv"
        case .samsung: return "tv"
        case .roku: return "tv.and.mediabox"
        case .demo: return "play.tv"
        case .generic: return "tv.and.hifispeaker.fill"
        }
    }

    static var manualChoices: [TVBrand] {
        [.generic, .lg, .samsung, .roku]
    }

    var manualLabel: String {
        switch self {
        case .generic: return "Auto-detect"
        default: return displayName
        }
    }
}
