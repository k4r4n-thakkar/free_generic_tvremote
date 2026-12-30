import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if let demo = model.demoClient {
                RemoteView(client: demo, demoClient: demo)
            } else if let lg = model.lgClient {
                RemoteView(client: lg, demoClient: nil)
            } else if let samsung = model.samsungClient {
                RemoteView(client: samsung, demoClient: nil)
            } else if let roku = model.rokuClient {
                RemoteView(client: roku, demoClient: nil)
            } else {
                DeviceListView()
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.isRemotePresented)
        .task {
            #if DEBUG
            await applyLaunchArguments()
            #endif
            await model.restoreLastRemoteIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await model.handleBecameActive() }
            }
        }
        .onChange(of: model.activeStatus) { _, status in
            guard let status, status.needsReconnect else { return }
            Task { await model.recoverConnectionIfNeeded() }
        }
    }

    #if DEBUG
    private func applyLaunchArguments() async {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-demo") {
            await model.openDemo()
            if let command = launchCommand(from: args) {
                await model.demoClient?.send(command)
            }
        } else if let index = args.firstIndex(of: "-connect"), args.indices.contains(index + 1) {
            let brand = launchBrand(from: args)
            let connectTask = Task {
                await model.addManual(host: args[index + 1], name: "TV", brand: brand)
            }
            if let pinIndex = args.firstIndex(of: "-pin"), args.indices.contains(pinIndex + 1) {
                for _ in 0..<40 {
                    if model.lgClient?.needsPairingPIN == true { break }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
                await model.lgClient?.submitPairingPIN(args[pinIndex + 1])
            }
            await connectTask.value
            if let command = launchCommand(from: args) {
                await model.sendToActiveRemote(command)
            }
        }
    }

    private func launchBrand(from args: [String]) -> TVBrand {
        guard let index = args.firstIndex(of: "-brand"), args.indices.contains(index + 1) else {
            return .generic
        }
        return TVBrand(rawValue: args[index + 1]) ?? .generic
    }

    private func launchCommand(from args: [String]) -> RemoteCommand? {
        guard let index = args.firstIndex(of: "-press"), args.indices.contains(index + 1) else { return nil }
        switch args[index + 1] {
        case "volumeUp": return .volumeUp
        case "volumeDown": return .volumeDown
        case "mute": return .mute
        case "home": return .home
        case "ok": return .ok
        case "power": return .power
        default: return nil
        }
    }
    #endif
}
