import SwiftUI

struct TouchpadView<Client: ObservableObject & TVRemoteClient>: View {
    @ObservedObject var client: Client
    @Environment(\.dismiss) private var dismiss
    @State private var lastPoint: CGPoint?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text("Drag to move the LG pointer. Tap to click.")
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Theme.panel)
                    .overlay(
                        Text("Touchpad")
                            .foregroundStyle(Theme.muted)
                    )
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if let lastPoint {
                                    let dx = Int((value.location.x - lastPoint.x).rounded())
                                    let dy = Int((value.location.y - lastPoint.y).rounded())
                                    if dx != 0 || dy != 0 {
                                        Task { await client.send(.pointerMove(dx: dx, dy: dy)) }
                                    }
                                }
                                lastPoint = value.location
                            }
                            .onEnded { value in
                                let distance = hypot(value.translation.width, value.translation.height)
                                if distance < 8 {
                                    Haptics.tap()
                                    Task { await client.send(.pointerClick) }
                                }
                                lastPoint = nil
                            }
                    )
                HStack {
                    RemoteButton(title: "Back") { Task { await client.send(.back) } }
                    RemoteButton(title: "Home") { Task { await client.send(.home) } }
                    RemoteButton(title: "OK") { Task { await client.send(.ok) } }
                }
            }
            .padding()
            .background(Theme.background)
            .navigationTitle("Pointer")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
