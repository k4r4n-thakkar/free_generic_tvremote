import SwiftUI

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    section(title: "About") {
                        Text("Free TV Remote controls a compatible webOS, Samsung, or Roku TV on the same Wi-Fi. There is no account, no ads, and no cloud service.")
                        Text("Use Demo Living Room TV to try every button without a television.")
                    }
                    section(title: "Privacy") {
                        Text(AppSupport.privacyPolicy)
                        Link("Privacy policy", destination: AppSupport.privacyPolicyURL)
                            .font(.headline)
                    }
                    section(title: "Support") {
                        Text("Email \(AppSupport.email) for help with pairing, discovery, or other issues.")
                        Link("Support page", destination: AppSupport.supportURL)
                            .font(.headline)
                        if let url = AppSupport.mailtoURL {
                            Link("Contact support", destination: url)
                                .font(.headline)
                        }
                    }
                    section(title: "Disclaimer") {
                        Text(AppSupport.disclaimer)
                    }
                    Text(AppSupport.copyright)
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                }
                .foregroundStyle(.white)
                .padding(20)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("About & Privacy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func section(title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            content()
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
