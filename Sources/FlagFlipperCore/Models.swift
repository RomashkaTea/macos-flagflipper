import Foundation

public enum FlagSource: String, Hashable, Sendable, Codable, CaseIterable {
    case systemDomain = "System Domain"
    case unifiedDomain = "Unified"
    case global = "Global"
    case customOverride = "Custom Override"
}

public enum DevelopmentPhase: Hashable, Sendable, Codable {
    case underDevelopment
    case codeComplete
    case featureComplete
    case unknown(String)

    public init(rawValue: String) {
        switch rawValue {
        case "UnderDevelopment":
            self = .underDevelopment
        case "CodeComplete":
            self = .codeComplete
        case "FeatureComplete":
            self = .featureComplete
        default:
            self = .unknown(rawValue)
        }
    }

    public var displayName: String {
        switch self {
        case .underDevelopment: return "UnderDevelopment"
        case .codeComplete: return "CodeComplete"
        case .featureComplete: return "FeatureComplete"
        case .unknown(let value): return value
        }
    }

    /// Per Apple's FeatureFlags semantics, FeatureComplete is enabled by default;
    /// UnderDevelopment and CodeComplete are disabled by default.
    public var defaultEnabled: Bool? {
        switch self {
        case .featureComplete: return true
        case .underDevelopment, .codeComplete: return false
        case .unknown: return nil
        }
    }
}

public struct FlagDefinition: Hashable, Sendable, Codable {
    public let domain: String
    public let name: String
    public var systemEnabled: Bool?
    public var unifiedEnabled: Bool?
    public var developmentPhase: DevelopmentPhase?
    public var disclosureUUID: String?
    public var disclosureGranted: Bool?
    public var globalEnabled: Bool?
    public var sources: Set<FlagSource>
    public var rawAttributes: [String: String]

    public init(
        domain: String,
        name: String,
        systemEnabled: Bool? = nil,
        unifiedEnabled: Bool? = nil,
        developmentPhase: DevelopmentPhase? = nil,
        disclosureUUID: String? = nil,
        disclosureGranted: Bool? = nil,
        globalEnabled: Bool? = nil,
        sources: Set<FlagSource> = [],
        rawAttributes: [String: String] = [:]
    ) {
        self.domain = domain
        self.name = name
        self.systemEnabled = systemEnabled
        self.unifiedEnabled = unifiedEnabled
        self.developmentPhase = developmentPhase
        self.disclosureUUID = disclosureUUID
        self.disclosureGranted = disclosureGranted
        self.globalEnabled = globalEnabled
        self.sources = sources
        self.rawAttributes = rawAttributes
    }
}

public enum StagedOverride: Hashable, Sendable {
    case unchanged
    case set(Bool)
    case remove
}

public struct FeatureFlag: Identifiable, Hashable, Sendable {
    public var id: String { "\(domain)/\(name)" }
    public let domain: String
    public let name: String
    public var definition: FlagDefinition?
    public var diskOverride: Bool?
    public var stagedOverride: StagedOverride

    public init(
        domain: String,
        name: String,
        definition: FlagDefinition? = nil,
        diskOverride: Bool? = nil,
        stagedOverride: StagedOverride = .unchanged
    ) {
        self.domain = domain
        self.name = name
        self.definition = definition
        self.diskOverride = diskOverride
        self.stagedOverride = stagedOverride
    }

    public var isCustomFlag: Bool {
        definition == nil
    }

    public var isOverriddenOnDisk: Bool {
        diskOverride != nil
    }

    public var isUnified: Bool {
        definition?.sources.contains(.unifiedDomain) == true
    }

    public var isDisclosureGated: Bool {
        definition?.disclosureUUID != nil
    }

    /// Resolved system default without user overrides.
    public var defaultEffectiveState: Bool? {
        guard let def = definition else { return nil }

        // Disclosure gate: if DisclosureRequired is set and not disclosed, default is false.
        if def.disclosureUUID != nil, def.disclosureGranted == false {
            return false
        }

        if let globalEnabled = def.globalEnabled {
            return globalEnabled
        }

        if let unifiedEnabled = def.unifiedEnabled {
            return unifiedEnabled
        }

        if let systemEnabled = def.systemEnabled {
            return systemEnabled
        }

        if let phase = def.developmentPhase {
            return phase.defaultEnabled
        }

        return nil
    }

    public var defaultExplanation: String {
        guard let def = definition else {
            return "Custom flag (not declared in /System/Library/FeatureFlags)"
        }

        if let uuid = def.disclosureUUID {
            if def.disclosureGranted == false {
                return "Blocked by DisclosureRequired (\(uuid) is not disclosed)"
            }
        }

        if let globalEnabled = def.globalEnabled {
            return "Global.plist sets Enabled = \(globalEnabled)"
        }

        if let unifiedEnabled = def.unifiedEnabled {
            return "Unified Domain sets Enabled = \(unifiedEnabled)"
        }

        if let systemEnabled = def.systemEnabled {
            return "System Domain sets Enabled = \(systemEnabled)"
        }

        if let phase = def.developmentPhase {
            let implied = phase.defaultEnabled.map { $0 ? "true" : "false" } ?? "unknown"
            return "DevelopmentPhase = \(phase.displayName) (implies \(implied))"
        }

        return "No explicit default value"
    }

    /// What the override on disk will be once staged changes are applied.
    public var targetOverride: Bool? {
        switch stagedOverride {
        case .unchanged:
            return diskOverride
        case .set(let value):
            return value
        case .remove:
            return nil
        }
    }

    public var hasPendingChange: Bool {
        targetOverride != diskOverride
    }

    /// Effective runtime state considering staged changes, disk overrides, and system defaults.
    public var effectiveState: Bool? {
        targetOverride ?? defaultEffectiveState
    }

    /// Effective state currently on disk (ignoring staged edits).
    public var diskEffectiveState: Bool? {
        diskOverride ?? defaultEffectiveState
    }
}

public struct PendingChange: Identifiable, Hashable, Sendable {
    public var id: String { "\(domain)/\(name)" }
    public let domain: String
    public let name: String
    public let previousOverride: Bool?
    public let newOverride: Bool?
    public let defaultState: Bool?

    public init(
        domain: String,
        name: String,
        previousOverride: Bool?,
        newOverride: Bool?,
        defaultState: Bool?
    ) {
        self.domain = domain
        self.name = name
        self.previousOverride = previousOverride
        self.newOverride = newOverride
        self.defaultState = defaultState
    }

    public var summaryText: String {
        let from = previousOverride.map { $0 ? "Override: ON" : "Override: OFF" }
            ?? "Default (\(defaultState.map { $0 ? "ON" : "OFF" } ?? "?"))"
        let to = newOverride.map { $0 ? "Override: ON" : "Override: OFF" }
            ?? "Reset to Default (\(defaultState.map { $0 ? "ON" : "OFF" } ?? "?"))"
        return "\(from) → \(to)"
    }
}

public struct FlagPreset: Codable, Sendable, Hashable {
    public var schemaVersion: Int
    public var name: String
    public var notes: String
    public var createdAt: Date
    public var macOSVersion: String
    public var overrides: [String: [String: Bool]]

    public init(
        schemaVersion: Int = 1,
        name: String,
        notes: String = "",
        createdAt: Date = Date(),
        macOSVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
        overrides: [String: [String: Bool]]
    ) {
        self.schemaVersion = schemaVersion
        self.name = name
        self.notes = notes
        self.createdAt = createdAt
        self.macOSVersion = macOSVersion
        self.overrides = overrides
    }

    public var totalOverrideCount: Int {
        overrides.values.reduce(0) { $0 + $1.count }
    }
}
