import SwiftUI

struct DeviceListView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var manualHost = ""
    @State private var manualName = ""

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        demoCard
                        scanCard
                        deviceSection(title: "Saved TVs", devices: model.savedDevices)
                        deviceSection(
                            title: "Found on Wi-Fi",
                            devices: model.discovery.devices.filter { found in
                                !model.savedDevices.contains(where: { $0.host == found.host })
                            }
                        )
                        helpCard
                    }
                    .padding(20)
                }
            }
            .navigationTitle("Free TV Remote")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add IP") { model.showingAddDevice = true }
                }
            }
            .sheet(isPresented: $model.showingAddDevice) {
                addSheet
            }
            .task {
                await model.scan()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, model.discovery.localNetworkDenied {
                    Task { await model.scan() }
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Control your TV over Wi-Fi")
                .font(.title2.weight(.semibold))
            Text("Built first for LG webOS. No account, no ads, and no cloud.")
                .foregroundStyle(Theme.muted)
        }
    }

    private var demoCard: some View {
        Button {
            Haptics.press()
            Task { await model.openDemo() }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "play.tv.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 44, height: 44)
                    .background(Theme.button)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Demo Living Room TV")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text("Try every button in the iPhone Simulator")
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundStyle(Theme.muted)
            }
            .padding(16)
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var scanCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.discovery.statusMessage)
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                Spacer()
                if model.discovery.isScanning {
                    ProgressView()
                }
            }
            Button {
                Task { await model.scan() }
            } label: {
                Label(model.discovery.isScanning ? "Scanning…" : "Scan for LG TVs", systemImage: "dot.radiowaves.left.and.right")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.discovery.isScanning)
            if model.discovery.localNetworkDenied {
                Text("On the iPhone, open Settings → Privacy & Security → Local Network and turn on Free TV Remote.")
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
            }
        }
        .padding(16)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func deviceSection(title: String, devices: [TVDevice]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !devices.isEmpty {
                Text(title)
                    .font(.headline)
                ForEach(devices) { device in
                    Button {
                        Haptics.press()
                        Task { await model.open(device) }
                    } label: {
                        HStack {
                            Image(systemName: device.brand.symbolName)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(device.name)
                                    .foregroundStyle(.white)
                                Text("\(device.brand.displayName) · \(device.host)")
                                    .font(.caption)
                                    .foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundStyle(Theme.muted)
                        }
                        .padding(14)
                        .background(Theme.panel)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Forget", role: .destructive) {
                            model.forget(device)
                        }
                    }
                }
            }
        }
    }

    private var helpCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("LG setup")
                .font(.headline)
            Text("Keep the iPhone and TV on the same Wi-Fi, and allow Local Network access. If Scan misses the TV, add its IP from the TV network settings. On first connect, accept the pairing prompt on the TV.")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
        }
        .padding(16)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var addSheet: some View {
        NavigationStack {
            Form {
                TextField("TV IP address", text: $manualHost)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Name (optional)", text: $manualName)
                Text("Use the TV’s IP from Settings → Network. For the Mac mock TV, enter 127.0.0.1.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("Add TV")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.showingAddDevice = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Connect") {
                        Task { await model.addManual(host: manualHost, name: manualName) }
                    }
                    .disabled(manualHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
