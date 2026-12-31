import Foundation

enum SizeFormatter {
    static func string(fromBytes bytes: Int64) -> String {
        let clamped = max(0, bytes)
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = clamped >= 1_000_000_000 ? [.useGB] : (clamped >= 1_000_000 ? [.useMB] : [.useKB, .useMB])
        formatter.countStyle = .file
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: clamped)
    }

    static func compactString(fromBytes bytes: Int64) -> String {
        let clamped = max(0, bytes)
        if clamped == 0 { return "0 MB" }
        let gb = Double(clamped) / 1_000_000_000.0
        if gb >= 1.0 {
            return String(format: "%.2f GB", gb)
        }
        let mb = Double(clamped) / 1_000_000.0
        if mb >= 10.0 {
            return String(format: "%.0f MB", mb)
        }
        if mb >= 0.1 {
            return String(format: "%.1f MB", mb)
        }
        let kb = max(1.0, Double(clamped) / 1_000.0)
        return String(format: "%.0f KB", kb)
    }
}
