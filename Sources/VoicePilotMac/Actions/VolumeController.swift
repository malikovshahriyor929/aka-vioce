import CoreAudio
import Foundation

/// The Mac's output volume. Uses AppleScript's built-in volume commands,
/// which need no permission and work for every app (Spotify, YouTube…).
@MainActor
enum VolumeController {
    /// `value`: "up", "down", "mute", "unmute", or a number 0-100.
    static func apply(_ rawValue: String) -> CommandResult {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "%", with: "")
        let current = currentVolume() ?? 50
        switch value {
        case "mute":
            run("set volume with output muted")
            return .ok("Muted.")
        case "unmute":
            run("set volume without output muted")
            return .ok("Sound is back on.")
        case "up":
            let target = min(100, current + 15)
            set(target)
            return .ok("Volume up to \(target)%.")
        case "down":
            let target = max(0, current - 15)
            set(target)
            return .ok("Volume down to \(target)%.")
        default:
            guard let number = Int(value), (0...100).contains(number) else {
                return .failed("I can set the volume up, down, mute, unmute, or 0-100%.")
            }
            set(number)
            return .ok("Volume set to \(number)%.")
        }
    }

    static func currentVolume() -> Int? {
        guard let script = NSAppleScript(source: "output volume of (get volume settings)") else { return nil }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        return error == nil ? Int(result.int32Value) : nil
    }

    private static func set(_ volume: Int) {
        run("set volume output volume \(volume) without output muted")
    }

    private static func run(_ source: String) {
        var error: NSDictionary?
        _ = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            SpeechLogStore.shared.append("Volume change failed: \(error)")
        }
    }

    /// "volume down", "too loud", "louder", "set volume to 30",
    /// "ovozni pasaytir", "тише" → the volume value, or nil.
    nonisolated static func parse(_ text: String) -> String? {
        let normalized = " " + StringNormalizer.normalize(text).replacingOccurrences(of: "’", with: "'") + " "
        if let match = normalized.range(of: #"volume (to )?(\d{1,3})( percent)? "#, options: .regularExpression) {
            let digits = normalized[match].filter(\.isNumber)
            if let number = Int(digits), number <= 100 { return String(number) }
        }
        let down = [
            " volume down ", " lower the volume ", " turn down the volume ", " turn the volume down ", " turn it down ",
            " quieter ", " too loud ", " so loud ", " ovozni pasaytir", " ovozini pasaytir", " ovozni kamaytir",
            " ovozini kamaytir", " sekinroq qil", " тише ", " убавь "
        ]
        let up = [
            " volume up ", " raise the volume ", " turn up the volume ", " turn the volume up ", " turn it up ",
            " louder ", " ovozni ko'tar", " ovozini ko'tar", " ovozni balandlat", " ovozini balandlat", " ovozni oshir",
            " ovozini oshir", " balandroq qil", " громче ", " прибавь "
        ]
        if down.contains(where: normalized.contains) { return "down" }
        if up.contains(where: normalized.contains) { return "up" }
        if normalized.contains(" unmute ") { return "unmute" }
        if normalized.contains(" mute ") { return "mute" }
        return nil
    }
}

extension VolumeController {
    /// Sets the output volume without unmuting side effects beyond that.
    static func setVolume(_ volume: Int) {
        run2("set volume output volume \(max(0, min(100, volume))) without output muted")
    }

    private static func run2(_ source: String) {
        var error: NSDictionary?
        _ = NSAppleScript(source: source)?.executeAndReturnError(&error)
    }
}

/// Turns the Mac's sound down while the user talks, like Siri, so the
/// microphone hears them rather than music or a video, then puts it back.
@MainActor
enum AudioDucker {
    private static var saved: (volume: Int, ducked: Int)?

    static func duck() {
        guard saved == nil, SystemAudio.isPlaying(), let current = VolumeController.currentVolume(), current > 12 else { return }
        let target = max(4, current / 4)
        VolumeController.setVolume(target)
        saved = (current, target)
        SpeechLogStore.shared.append("Ducked the Mac's volume \(current)% → \(target)% while listening")
    }

    static func restore() {
        guard let saved else { return }
        self.saved = nil
        // If the user changed the volume meanwhile, leave their choice.
        if let now = VolumeController.currentVolume(), abs(now - saved.ducked) > 2 { return }
        VolumeController.setVolume(saved.volume)
    }
}


/// Whether another app is playing sound right now (music, a video, a
/// call). VoicePilot's own microphone engine and Apple's speech daemon also
/// hold the output device open, so they do not count.
enum SystemAudio {
    private static let ignoredProcesses: Set<String> = ["corespeechd", "coreaudiod", "VoicePilotMac", "assistantd"]

    static func isPlaying() -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr, size > 0 else {
            return false
        }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &objects) == noErr else {
            return false
        }
        let ownPID = getpid()
        for object in objects {
            var running: UInt32 = 0
            var valueSize = UInt32(MemoryLayout<UInt32>.size)
            var property = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningOutput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            guard AudioObjectGetPropertyData(object, &property, 0, nil, &valueSize, &running) == noErr, running != 0 else { continue }
            var pid: pid_t = 0
            valueSize = UInt32(MemoryLayout<pid_t>.size)
            property.mSelector = kAudioProcessPropertyPID
            guard AudioObjectGetPropertyData(object, &property, 0, nil, &valueSize, &pid) == noErr, pid != ownPID else { continue }
            var name = [CChar](repeating: 0, count: 256)
            proc_name(pid, &name, UInt32(name.count))
            if !ignoredProcesses.contains(String(cString: name)) { return true }
        }
        return false
    }
}
