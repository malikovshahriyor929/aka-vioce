import Foundation
import SwiftUI

enum HUDState: Equatable {
    case idle
    case listening
    case speaking
    case processing
    case success
    case warning
    case error
    case permissionNeeded
    case stopped

    var title: String {
        switch self {
        case .idle: "VoicePilot ready"
        case .listening: "Listening"
        case .speaking: "Speaking"
        case .processing: "Processing"
        case .success: "Action complete"
        case .warning: "Warning"
        case .error: "Needs attention"
        case .permissionNeeded: "Permission needed"
        case .stopped: "Stopped"
        }
    }

    var tint: Color {
        switch self {
        case .idle: .white.opacity(0.72)
        case .listening: .cyan
        case .speaking: .mint
        case .processing: .orange
        case .success: .mint
        case .warning: .yellow
        case .error: .red
        case .permissionNeeded: .orange
        case .stopped: .gray
        }
    }
}
