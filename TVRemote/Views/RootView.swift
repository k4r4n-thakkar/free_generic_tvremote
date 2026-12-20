import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            if let demo = model.demoClient {
                RemoteView(client: demo, demoClient: demo)
            } else if let lg = model.lgClient {
                RemoteView(client: lg, demoClient: nil)
            } else {
                DeviceListView()
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.isRemotePresented)
        .task {
            await applyLaunchArguments()
        }
    }

    private func applyLaunchArguments() async {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-demo") {
            await model.openDemo()
            if let command = launchCommand(from: args) {
                await model.demoClient?.send(command)
            }
        } else if let index = args.firstIndex(of: "-connect"), args.indices.contains(index + 1) {
            await model.addManual(host: args[index + 1], name: "LG TV")
            if let command = launchCommand(from: args) {
                await model.lgClient?.send(command)
            }
        }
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
}
