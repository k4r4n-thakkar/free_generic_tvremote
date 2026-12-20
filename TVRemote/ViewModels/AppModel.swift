import Foundation
import Combine

@MainActor
final class AppModel: ObservableObject {
    @Published var discovery = TVDiscoveryService()
    @Published var savedDevices: [TVDevice] = []
    @Published var demoClient: DemoTVClient?
    @Published var lgClient: LGWebOSClient?
    @Published var showingAddDevice = false
    @Published var banner: String?

    private var cancellables: Set<AnyCancellable> = []

    init() {
        savedDevices = Self.uniqued(CredentialStore.shared.savedDevices())
        CredentialStore.shared.saveDevices(savedDevices)
        discovery.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    var isRemotePresented: Bool {
        demoClient != nil || lgClient != nil
    }

    func scan() async {
        await discovery.scan()
        mergeSaved(discovery.devices)
    }

    func openDemo() async {
        closeRemote()
        let client = DemoTVClient()
        demoClient = client
        bind(client)
        await client.connect()
    }

    func open(_ device: TVDevice) async {
        if device.isDemo {
            await openDemo()
            return
        }
        closeRemote()
        remember(device)
        let client = LGWebOSClient(device: device)
        lgClient = client
        bind(client)
        await client.connect()
        if client.status == .connected {
            remember(client.device)
            Haptics.success()
        } else if case .failed = client.status {
            Haptics.error()
        }
    }

    func addManual(host: String, name: String) async {
        let trimmed = NetworkInfo.normalizedHost(host)
        guard !trimmed.isEmpty else { return }
        let device = discovery.device(forManualHost: trimmed, name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        showingAddDevice = false
        await open(device)
    }

    func closeRemote() {
        demoClient?.disconnect()
        lgClient?.disconnect()
        demoClient = nil
        lgClient = nil
    }

    func forget(_ device: TVDevice) {
        savedDevices.removeAll { $0.id == device.id }
        CredentialStore.shared.saveDevices(savedDevices)
        CredentialStore.shared.clearClientKey(for: device.host)
    }

    private func remember(_ device: TVDevice) {
        guard !device.isDemo else { return }
        var normalized = device
        normalized.host = NetworkInfo.normalizedHost(device.host)
        normalized.id = normalized.host
        if let index = savedDevices.firstIndex(where: { $0.host == normalized.host }) {
            savedDevices[index] = normalized
        } else {
            savedDevices.append(normalized)
        }
        CredentialStore.shared.saveDevices(savedDevices)
    }

    private static func uniqued(_ devices: [TVDevice]) -> [TVDevice] {
        var seen: [String: TVDevice] = [:]
        for device in devices {
            var normalized = device
            normalized.host = NetworkInfo.normalizedHost(device.host)
            normalized.id = normalized.host
            seen[normalized.host] = normalized
        }
        return seen.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func mergeSaved(_ discovered: [TVDevice]) {
        for device in discovered {
            remember(device)
        }
    }

    private func bind(_ client: some ObservableObject) {
        client.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }
}
