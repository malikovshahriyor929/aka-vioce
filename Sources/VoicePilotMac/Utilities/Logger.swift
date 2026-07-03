import Foundation
import os

enum VoicePilotLog {
    static let app = Logger(subsystem: "VoicePilotMac", category: "App")
    static let speech = Logger(subsystem: "VoicePilotMac", category: "Speech")
    static let actions = Logger(subsystem: "VoicePilotMac", category: "Actions")
    static let accessibility = Logger(subsystem: "VoicePilotMac", category: "Accessibility")
}
