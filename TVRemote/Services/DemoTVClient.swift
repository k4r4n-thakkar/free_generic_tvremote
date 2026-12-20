import Foundation

@MainActor
final class DemoTVClient: ObservableObject, TVRemoteClient {
    @Published private(set) var device: TVDevice
    @Published private(set) var status: ConnectionStatus = .idle
    @Published private(set) var volume = 18
    @Published private(set) var isMuted = false
    @Published private(set) var isPoweredOn = true
    @Published private(set) var currentAppName = "Home"
    @Published private(set) var apps: [TVAppItem] = TVAppItem.lgPresets
    @Published private(set) var inputs: [TVInput] = [
        TVInput(id: "hdmi1", name: "HDMI 1"),
        TVInput(id: "hdmi2", name: "HDMI 2"),
        TVInput(id: "livetv", name: "Live TV")
    ]
    @Published private(set) var lastCommand = "Demo TV ready"
    @Published private(set) var channel = 7
    @Published private(set) var typedText = ""
    @Published private(set) var pointerX = 0
    @Published private(set) var pointerY = 0

    init(device: TVDevice = .demo()) {
        self.device = device
    }

    func connect() async {
        status = .connecting
        try? await Task.sleep(nanoseconds: 250_000_000)
        status = .connected
        lastCommand = "Demo TV connected"
    }

    func disconnect() {
        status = .disconnected
    }

    func send(_ command: RemoteCommand) async {
        lastCommand = command.title
        guard isPoweredOn || command == .power || command == .powerOn else {
            lastCommand = "TV is off"
            return
        }

        switch command {
        case .power:
            isPoweredOn.toggle()
            lastCommand = isPoweredOn ? "Power On" : "Power Off"
        case .powerOn:
            isPoweredOn = true
        case .powerOff:
            isPoweredOn = false
        case .volumeUp:
            if !isMuted { volume = min(100, volume + 1) }
        case .volumeDown:
            if !isMuted { volume = max(0, volume - 1) }
        case .mute:
            isMuted.toggle()
        case .channelUp:
            channel += 1
            currentAppName = "Live TV"
        case .channelDown:
            channel = max(1, channel - 1)
            currentAppName = "Live TV"
        case .home:
            currentAppName = "Home"
        case .input:
            currentAppName = "Input"
        case .launchApp(let id):
            currentAppName = apps.first(where: { $0.id == id })?.name ?? id
        case .text(let value):
            typedText += value
        case .backspace:
            if !typedText.isEmpty { typedText.removeLast() }
        case .enter:
            lastCommand = "Enter"
        case .digit(let n):
            typedText += "\(n)"
        case .pointerMove(let dx, let dy):
            pointerX += dx
            pointerY += dy
        case .pointerClick:
            lastCommand = "Click"
        default:
            break
        }
    }

    func refreshState() async {}

    func switchInput(_ input: TVInput) async {
        currentAppName = input.name
        lastCommand = input.name
    }
}
