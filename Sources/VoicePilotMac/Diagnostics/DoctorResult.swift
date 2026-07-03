import Foundation

enum DoctorSeverity: String, Sendable {
    case pass = "PASS"
    case warning = "WARNING"
    case fail = "FAIL"
}

struct DoctorResult: Identifiable, Sendable {
    let id = UUID()
    let severity: DoctorSeverity
    let title: String
    let detail: String

    var reportLine: String {
        "\(severity.rawValue) - \(title): \(detail)"
    }
}
