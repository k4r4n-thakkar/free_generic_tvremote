import SwiftUI

struct RemoteButton: View {
    var title: String? = nil
    var systemName: String? = nil
    var fill: Color = Theme.button
    var foreground: Color = .white
    var width: CGFloat? = nil
    var height: CGFloat = 52
    var action: () -> Void

    var body: some View {
        Button(action: {
            Haptics.tap()
            action()
        }) {
            VStack(spacing: 4) {
                if let systemName {
                    Image(systemName: systemName)
                        .font(.system(size: 18, weight: .semibold))
                }
                if let title {
                    Text(title)
                        .font(.system(size: title.count > 3 ? 12 : 16, weight: .semibold))
                }
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: width == nil ? .infinity : width, minHeight: height)
            .frame(width: width, height: height)
            .background(fill)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
