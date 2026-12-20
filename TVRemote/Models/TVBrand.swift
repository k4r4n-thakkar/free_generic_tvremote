import Foundation

enum TVBrand: String, Codable, CaseIterable, Identifiable {
    case lg
    case demo
    case generic

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .lg: return "LG webOS"
        case .demo: return "Demo TV"
        case .generic: return "Generic"
        }
    }

    var symbolName: String {
        switch self {
        case .lg: return "tv"
        case .demo: return "play.tv"
        case .generic: return "tv.and.hifispeaker.fill"
        }
    }
}
