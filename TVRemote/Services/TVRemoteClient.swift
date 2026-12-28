import Foundation

@MainActor
protocol TVRemoteClient: AnyObject {
    var device: TVDevice { get }
    var status: ConnectionStatus { get }
    var volume: Int { get }
    var isMuted: Bool { get }
    var isPoweredOn: Bool { get }
    var currentAppName: String { get }
    var apps: [TVAppItem] { get }
    var inputs: [TVInput] { get }
    var lastCommand: String { get }

    var privateListeningSupport: PrivateListeningSupport { get }
    var isPrivateListening: Bool { get }
    var privateListeningStatus: String { get }

    func connect() async
    func disconnect()
    func send(_ command: RemoteCommand) async
    func refreshState() async
    func switchInput(_ input: TVInput) async
    func togglePrivateListening() async
}

extension TVRemoteClient {
    var privateListeningSupport: PrivateListeningSupport { .unavailable(PrivateListeningSupport.unsupportedBrandMessage(for: device.brand)) }
    var isPrivateListening: Bool { false }
    var privateListeningStatus: String { "" }

    func togglePrivateListening() async {}
}
