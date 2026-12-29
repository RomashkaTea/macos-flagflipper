import Foundation

public enum OverrideApplyError: LocalizedError, Sendable {
    case emptyPlan
    case invalidDomainName(String)
    case serializationFailed(String)
    case userCancelled
    case executionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyPlan:
            return "No pending changes to apply."
        case .invalidDomainName(let domain):
            return "Invalid domain name '\(domain)'. Domain names cannot contain path separators."
        case .serializationFailed(let detail):
            return "Failed to serialize plist: \(detail)"
        case .userCancelled:
            return "Administrator authentication was cancelled."
        case .executionFailed(let message):
            return "Failed to apply overrides: \(message)"
        }
    }
}

public struct DomainWriteOperation: Sendable, Hashable {
    public let domain: String
    public let plistData: Data? // nil means delete the override plist file

    public init(domain: String, plistData: Data?) {
        self.domain = domain
        self.plistData = plistData
    }

    public var isDeletion: Bool { plistData == nil }
}

public struct OverridePlan: Sendable {
    public let overrideDomainsURL: URL
    public let operations: [DomainWriteOperation]

    public init(overrideDomainsURL: URL, operations: [DomainWriteOperation]) {
        self.overrideDomainsURL = overrideDomainsURL
        self.operations = operations
    }

    public var isEmpty: Bool { operations.isEmpty }
}

public enum OverrideApplier {
    /// Builds an atomic per-domain write/delete plan while preserving unrelated keys
    /// in any existing `/Library/Preferences/FeatureFlags/Domain/<Domain>.plist`.
    public static func buildPlan(
        changes: [PendingChange],
        overrideDomainsURL: URL = FeatureFlagPaths.systemDefault.overrideDomainsURL
    ) throws -> OverridePlan {
        guard !changes.isEmpty else {
            return OverridePlan(overrideDomainsURL: overrideDomainsURL, operations: [])
        }

        let grouped = Dictionary(grouping: changes, by: \.domain)
        var operations: [DomainWriteOperation] = []

        for domain in grouped.keys.sorted() {
            guard isValidDomainName(domain) else {
                throw OverrideApplyError.invalidDomainName(domain)
            }

            let targetURL = overrideDomainsURL.appendingPathComponent("\(domain).plist")
            var dict: [String: Any] = [:]

            if FileManager.default.fileExists(atPath: targetURL.path),
               let existingData = try? Data(contentsOf: targetURL),
               let existingPlist = try? PropertyListSerialization.propertyList(
                   from: existingData,
                   options: [],
                   format: nil
               ) as? [String: Any] {
                dict = existingPlist
            }

            for change in grouped[domain] ?? [] {
                if let newValue = change.newOverride {
                    var flagEntry = (dict[change.name] as? [String: Any]) ?? [:]
                    flagEntry["Enabled"] = newValue
                    dict[change.name] = flagEntry
                } else {
                    dict.removeValue(forKey: change.name)
                }
            }

            if dict.isEmpty {
                operations.append(DomainWriteOperation(domain: domain, plistData: nil))
            } else {
                do {
                    let data = try PropertyListSerialization.data(
                        fromPropertyList: dict,
                        format: .xml,
                        options: 0
                    )
                    operations.append(DomainWriteOperation(domain: domain, plistData: data))
                } catch {
                    throw OverrideApplyError.serializationFailed("\(domain): \(error.localizedDescription)")
                }
            }
        }

        return OverridePlan(overrideDomainsURL: overrideDomainsURL, operations: operations)
    }

    /// Direct non-privileged write (for tests or writable directories).
    public static func applyDirectly(plan: OverridePlan) throws {
        guard !plan.isEmpty else { throw OverrideApplyError.emptyPlan }
        let fm = FileManager.default
        try fm.createDirectory(at: plan.overrideDomainsURL, withIntermediateDirectories: true)

        for op in plan.operations {
            let targetURL = plan.overrideDomainsURL.appendingPathComponent("\(op.domain).plist")
            if let data = op.plistData {
                try data.write(to: targetURL, options: .atomic)
            } else if fm.fileExists(atPath: targetURL.path) {
                try fm.removeItem(at: targetURL)
            }
        }
    }

    /// Generates a self-contained `sudo` shell script users can inspect or copy.
    public static func previewShellCommands(for changes: [PendingChange], overrideDomainsURL: URL = FeatureFlagPaths.systemDefault.overrideDomainsURL) -> String {
        guard !changes.isEmpty else { return "# No pending changes" }
        var lines: [String] = [
            "#!/bin/zsh",
            "set -e",
            "sudo mkdir -p \(shellQuote(overrideDomainsURL.path))"
        ]

        let grouped = Dictionary(grouping: changes, by: \.domain)
        for domain in grouped.keys.sorted() {
            let plistPath = overrideDomainsURL.appendingPathComponent("\(domain).plist").path
            let quotedPath = shellQuote(plistPath)
            for change in (grouped[domain] ?? []).sorted(by: { $0.name < $1.name }) {
                let flagKey = "\(change.name):Enabled"
                if let newValue = change.newOverride {
                    let boolStr = newValue ? "true" : "false"
                    lines.append("sudo /usr/libexec/PlistBuddy -c \(shellQuote("Add :\(change.name) dict")) \(quotedPath) 2>/dev/null || true")
                    lines.append("sudo /usr/libexec/PlistBuddy -c \(shellQuote("Set :\(flagKey) \(boolStr)")) \(quotedPath) 2>/dev/null || sudo /usr/libexec/PlistBuddy -c \(shellQuote("Add :\(flagKey) bool \(boolStr)")) \(quotedPath)")
                } else {
                    lines.append("sudo /usr/libexec/PlistBuddy -c \(shellQuote("Delete :\(change.name)")) \(quotedPath) 2>/dev/null || true")
                }
            }
            lines.append("sudo chmod 644 \(quotedPath) 2>/dev/null || true")
        }

        return lines.joined(separator: "\n")
    }

    /// Applies the plan using macOS native administrator privilege escalation (`osascript`).
    public static func applyWithAdminPrivileges(plan: OverridePlan) async throws {
        guard !plan.isEmpty else { throw OverrideApplyError.emptyPlan }

        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("flagflipper-\(UUID().uuidString)")
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        defer {
            try? fm.removeItem(at: stagingDir)
        }

        var commands: [String] = [
            "mkdir -p \(shellQuote(plan.overrideDomainsURL.path))",
            "chown root:wheel \(shellQuote(plan.overrideDomainsURL.path))",
            "chmod 755 \(shellQuote(plan.overrideDomainsURL.path))"
        ]

        for op in plan.operations {
            let destPath = plan.overrideDomainsURL.appendingPathComponent("\(op.domain).plist").path
            if let data = op.plistData {
                let stagedFile = stagingDir.appendingPathComponent("\(op.domain).plist")
                try data.write(to: stagedFile, options: .atomic)
                commands.append("cp \(shellQuote(stagedFile.path)) \(shellQuote(destPath))")
                commands.append("chown root:wheel \(shellQuote(destPath))")
                commands.append("chmod 644 \(shellQuote(destPath))")
            } else {
                commands.append("rm -f \(shellQuote(destPath))")
            }
        }

        let shellCommand = commands.joined(separator: " && ")
        let escapedForAppleScript = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = "do shell script \"\(escapedForAppleScript)\" with administrator privileges"

        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", appleScript]

            let stderrPipe = Pipe()
            process.standardError = stderrPipe
            process.standardOutput = Pipe()

            try process.run()
            process.waitUntilExit()

            if process.terminationStatus != 0 {
                let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                let stderrText = String(data: stderrData, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Unknown error"

                if stderrText.contains("-128") || stderrText.localizedCaseInsensitiveContains("User canceled") {
                    throw OverrideApplyError.userCancelled
                }
                throw OverrideApplyError.executionFailed(stderrText)
            }
        }.value
    }

    public static func isValidDomainName(_ domain: String) -> Bool {
        !domain.isEmpty
            && !domain.contains("/")
            && !domain.contains("\\")
            && !domain.contains("..")
            && domain.trimmingCharacters(in: .whitespacesAndNewlines) == domain
    }

    private static func shellQuote(_ string: String) -> String {
        "'" + string.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
