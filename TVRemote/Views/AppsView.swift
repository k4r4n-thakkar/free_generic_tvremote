import SwiftUI

struct AppsView<Client: ObservableObject & TVRemoteClient>: View {
    @ObservedObject var client: Client
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(client.apps) { app in
                        Button {
                            Haptics.tap()
                            Task {
                                await client.send(.launchApp(app.id))
                                dismiss()
                            }
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: app.symbolName)
                                    .font(.title2)
                                Text(app.name)
                                    .font(.caption)
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 88)
                            .background(Theme.button)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
            .background(Theme.background)
            .navigationTitle("Apps")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
