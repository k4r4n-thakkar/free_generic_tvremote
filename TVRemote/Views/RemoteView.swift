import SwiftUI

struct RemoteView<Client: ObservableObject & TVRemoteClient>: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var client: Client
    var demoClient: DemoTVClient?

    @State private var showNumbers = false
    @State private var showApps = false
    @State private var showKeyboard = false
    @State private var showTouchpad = false
    @State private var showInputs = false
    @State private var keyboardText = ""
    @State private var listeningMessage: String?

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 10) {
                    topBar
                    statusCard
                    if let demoClient {
                        DemoTVScreen(client: demoClient)
                    }
                    powerRow
                    listeningRow
                    rockerRow
                    dpad
                    navRow
                    mediaRow
                    extrasRow
                    if showNumbers { numberPad }
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)
                .padding(.bottom, 16)
            }
        }
        .sheet(isPresented: $showApps) { AppsView(client: client) }
        .sheet(isPresented: $showTouchpad) { TouchpadView(client: client) }
        .sheet(isPresented: $showKeyboard) { keyboardSheet }
        .alert("Private listening", isPresented: Binding(
            get: { listeningMessage != nil },
            set: { if !$0 { listeningMessage = nil } }
        )) {
            Button("OK", role: .cancel) { listeningMessage = nil }
        } message: {
            Text(listeningMessage ?? "")
        }
        .confirmationDialog("Input", isPresented: $showInputs, titleVisibility: .visible) {
            ForEach(client.inputs) { input in
                Button(input.name) {
                    Task { await switchInput(input) }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                model.closeRemote()
            } label: {
                Label("TVs", systemImage: "chevron.left")
                    .font(.headline)
            }
            Spacer()
            Text(client.device.name)
                .font(.headline)
            Spacer()
            Circle()
                .fill(client.status == .connected ? Theme.success : Theme.accent)
                .frame(width: 10, height: 10)
        }
        .foregroundStyle(.white)
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(client.status.label)
                .font(.subheadline.weight(.semibold))
            HStack {
                Text(client.isPoweredOn ? "On" : "Off")
                Text("·")
                Text(client.isMuted ? "Muted" : "Vol \(client.volume)")
                if !client.currentAppName.isEmpty {
                    Text("·")
                    Text(client.currentAppName)
                        .lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.muted)
            if !client.lastCommand.isEmpty {
                Text("Last: \(client.lastCommand)")
                    .font(.caption2)
                    .foregroundStyle(Theme.muted)
            }
            if model.isRecoveringConnection, client.status != .connected {
                Text("Reconnecting…")
                    .font(.caption.weight(.semibold))
            } else if case .failed = client.status {
                Button("Retry") {
                    Task { await model.recoverConnectionIfNeeded() }
                }
                .font(.caption.weight(.semibold))
            } else if client.status == .disconnected {
                Button("Reconnect") {
                    Task { await model.recoverConnectionIfNeeded() }
                }
                .font(.caption.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var powerRow: some View {
        HStack(spacing: 10) {
            RemoteButton(title: "Power", systemName: "power", fill: Theme.power) {
                Task { await client.send(.power) }
            }
            RemoteButton(title: "Input", systemName: "rectangle.on.rectangle") {
                if client.inputs.isEmpty {
                    Task { await client.send(.input) }
                } else {
                    showInputs = true
                }
            }
            RemoteButton(title: "Mute", systemName: client.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") {
                Task { await client.send(.mute) }
            }
        }
    }

    private var listeningRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            RemoteButton(
                title: client.isPrivateListening ? "Stop Listening" : "Listen Privately",
                systemName: client.isPrivateListening ? "headphones" : "headphones",
                fill: client.isPrivateListening ? Theme.accent : Theme.button,
                height: 56
            ) {
                Task { await toggleListening() }
            }
            Text(listeningCaption)
                .font(.caption)
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var listeningCaption: String {
        if client.isPrivateListening {
            return client.privateListeningStatus.isEmpty ? "TV sound is playing on this phone." : client.privateListeningStatus
        }
        if !client.privateListeningStatus.isEmpty {
            return client.privateListeningStatus
        }
        return client.privateListeningSupport.message
    }

    private func toggleListening() async {
        if !client.privateListeningSupport.isAvailable {
            listeningMessage = client.privateListeningSupport.message
            return
        }
        await client.togglePrivateListening()
        if !client.isPrivateListening, !client.privateListeningStatus.isEmpty, client.privateListeningStatus != "Listening on this phone" {
            listeningMessage = client.privateListeningStatus
        }
    }

    private var rockerRow: some View {
        HStack(spacing: 16) {
            rocker(title: "VOL", up: .volumeUp, down: .volumeDown)
            rocker(title: "CH", up: .channelUp, down: .channelDown)
        }
    }

    private func rocker(title: String, up: RemoteCommand, down: RemoteCommand) -> some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.muted)
            RemoteButton(systemName: "plus", height: 48) {
                Task { await client.send(up) }
            }
            RemoteButton(systemName: "minus", height: 48) {
                Task { await client.send(down) }
            }
        }
        .padding(10)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var dpad: some View {
        VStack(spacing: 8) {
            RemoteButton(systemName: "chevron.up", width: 72, height: 50) {
                Task { await client.send(.up) }
            }
            HStack(spacing: 8) {
                RemoteButton(systemName: "chevron.left", width: 72, height: 50) {
                    Task { await client.send(.left) }
                }
                RemoteButton(title: "OK", fill: Theme.ok, width: 72, height: 50) {
                    Task { await client.send(.ok) }
                }
                RemoteButton(systemName: "chevron.right", width: 72, height: 50) {
                    Task { await client.send(.right) }
                }
            }
            RemoteButton(systemName: "chevron.down", width: 72, height: 50) {
                Task { await client.send(.down) }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var navRow: some View {
        HStack(spacing: 10) {
            RemoteButton(title: "Back", systemName: "arrow.uturn.backward") {
                Task { await client.send(.back) }
            }
            RemoteButton(title: "Home", systemName: "house.fill") {
                Task { await client.send(.home) }
            }
            RemoteButton(title: "Menu", systemName: "line.3.horizontal") {
                Task { await client.send(.menu) }
            }
        }
    }

    private var mediaRow: some View {
        HStack(spacing: 10) {
            RemoteButton(systemName: "backward.fill") { Task { await client.send(.rewind) } }
            RemoteButton(systemName: "play.fill") { Task { await client.send(.play) } }
            RemoteButton(systemName: "pause.fill") { Task { await client.send(.pause) } }
            RemoteButton(systemName: "forward.fill") { Task { await client.send(.fastForward) } }
        }
    }

    private var extrasRow: some View {
        HStack(spacing: 10) {
            RemoteButton(title: "123") { showNumbers.toggle() }
            RemoteButton(title: "Apps") { showApps = true }
            RemoteButton(title: "Pad") { showTouchpad = true }
            RemoteButton(title: "ABC") { showKeyboard = true }
        }
    }

    private var numberPad: some View {
        VStack(spacing: 8) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(1...3, id: \.self) { column in
                        let digit = row * 3 + column
                        RemoteButton(title: "\(digit)") {
                            Task { await client.send(.digit(digit)) }
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                RemoteButton(title: "Info") { Task { await client.send(.info) } }
                RemoteButton(title: "0") { Task { await client.send(.digit(0)) } }
                RemoteButton(title: "Exit") { Task { await client.send(.exit) } }
            }
        }
    }

    private var keyboardSheet: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TextField("Type on the TV", text: $keyboardText)
                    .textFieldStyle(.roundedBorder)
                    .padding()
                HStack {
                    Button("Send") {
                        Task {
                            await client.send(.text(keyboardText))
                            keyboardText = ""
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Enter") { Task { await client.send(.enter) } }
                    Button("Delete") { Task { await client.send(.backspace) } }
                }
                Spacer()
            }
            .navigationTitle("Keyboard")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { showKeyboard = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func switchInput(_ input: TVInput) async {
        await client.switchInput(input)
    }
}
