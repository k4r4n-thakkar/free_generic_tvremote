import SwiftUI

struct DemoTVScreen: View {
    @ObservedObject var client: DemoTVClient

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("SIMULATED TV")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Theme.muted)
                Spacer()
                Text(client.isPoweredOn ? "LIVE" : "STANDBY")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(client.isPoweredOn ? Theme.success : Theme.accent)
            }
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(client.isPoweredOn ? Color.black : Color(white: 0.08))
                if client.isPoweredOn {
                    VStack(spacing: 6) {
                        Text(client.currentAppName)
                            .font(.title3.weight(.semibold))
                        Text("CH \(client.channel)  ·  Vol \(client.isMuted ? 0 : client.volume)")
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                        if !client.typedText.isEmpty {
                            Text(client.typedText)
                                .font(.footnote.monospaced())
                        }
                    }
                    .foregroundStyle(.white)
                } else {
                    Text("TV is off")
                        .foregroundStyle(Theme.muted)
                }
            }
            .frame(height: 110)
        }
        .padding(12)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
