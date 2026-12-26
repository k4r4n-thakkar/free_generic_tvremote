import Foundation

enum ConnectionStatus: Equatable {
    case idle
    case connecting
    case pairing
    case connected
    case disconnected
    case failed(String)

    var label: String {
        switch self {
        case .idle: return "Ready"
        case .connecting: return "Connecting…"
        case .pairing: return "Accept the prompt on the TV"
        case .connected: return "Connected"
        case .disconnected: return "Disconnected"
        case .failed(let message): return message
        }
    }

    var isBusy: Bool {
        self == .connecting || self == .pairing
    }

    var needsReconnect: Bool {
        switch self {
        case .disconnected, .failed:
            return true
        case .idle, .connecting, .pairing, .connected:
            return false
        }
    }
}
