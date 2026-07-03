import SwiftUI

struct CursorAssistantView: View {
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color.cyan.opacity(0.28),
                            Color.cyan.opacity(0.08),
                            Color.clear
                        ],
                        center: .center,
                        startRadius: 2,
                        endRadius: 24
                    )
                )
                .frame(width: 46, height: 46)
                .scaleEffect(pulse ? 1.06 : 0.94)

            Circle()
                .stroke(Color.white.opacity(0.44), lineWidth: 1)
                .frame(width: 24, height: 24)
                .background(Color.black.opacity(0.20), in: Circle())

            Circle()
                .fill(Color.cyan.opacity(0.9))
                .frame(width: 6, height: 6)
                .shadow(color: Color.cyan.opacity(0.86), radius: 8)
        }
        .frame(width: 52, height: 52)
        .onAppear { pulse = true }
        .animation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true), value: pulse)
    }
}
