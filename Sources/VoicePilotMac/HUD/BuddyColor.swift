import SwiftUI

/// The cursor buddy's colour, shared by the buddy, its bubbles and the notch.
enum BuddyColor: String, CaseIterable, Identifiable {
    case blue
    case teal
    case orange
    case pink
    case purple

    var id: String { rawValue }

    var title: String {
        switch self {
        case .blue: "Blue"
        case .teal: "Teal"
        case .orange: "Orange"
        case .pink: "Pink"
        case .purple: "Purple"
        }
    }

    var color: Color {
        switch self {
        case .blue: Color(red: 0.12, green: 0.62, blue: 1)
        case .teal: Color(red: 0.13, green: 0.74, blue: 0.55)
        case .orange: Color(red: 1, green: 0.56, blue: 0.18)
        case .pink: Color(red: 1, green: 0.36, blue: 0.62)
        case .purple: Color(red: 0.6, green: 0.45, blue: 1)
        }
    }

    /// Text on a bubble filled with `color`.
    var onColor: Color { .white }
}
