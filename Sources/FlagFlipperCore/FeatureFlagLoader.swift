import Foundation

public struct FeatureFlagPaths: Sendable {
    public let systemDomainsURL: URL
    public let unifiedDomainsURL: URL
    public let globalPlistURL: URL
    public let globalDisclosuresURL: URL
    public let overrideDomainsURL: URL

    public init(
        systemDomainsURL: URL = URL(fileURLWithPath: "/System/Library/FeatureFlags/Domain"),
        unifiedDomainsURL: URL = URL(fileURLWithPath: "/System/Library/FeatureFlags/Unified/Domain"),
        globalPlistURL: URL = URL(fileURLWithPath: "/System/Library/FeatureFlags/Global.plist"),
        globalDisclosuresURL: URL = URL(fileURLWithPath: "/System/Library/FeatureFlags/GlobalDisclosures.plist"),
        overrideDomainsURL: URL = URL(fileURLWithPath: "/Library/Preferences/FeatureFlags/Domain")
    ) {
        self.systemDomainsURL = systemDomainsURL
        self.unifiedDomainsURL = unifiedDomainsURL
        self.globalPlistURL = globalPlistURL
        self.globalDisclosuresURL = globalDisclosuresURL
        self.overrideDomainsURL = overrideDomainsURL
    }

    public static let systemDefault = FeatureFlagPaths()
}

public struct LoadedFlagCatalog: Sendable {
    public let flags: [FeatureFlag]
    public let domains: [String]
    public let disclosuresCount: Int
    public let warnings: [String]

    public init(
        flags: [FeatureFlag],
        domains: [String],
        disclosuresCount: Int,
        warnings: [String]
    ) {
        self.flags = flags
        self.domains = domains
        self.disclosuresCount = disclosuresCount
        self.warnings = warnings
    }
}

public struct FeatureFlagLoader: Sendable {
    public let paths: FeatureFlagPaths

    public init(paths: FeatureFlagPaths = .systemDefault) {
        self.paths = paths
    }

    public func loadAll() -> LoadedFlagCatalog {
        var warnings: [String] = []
        let disclosures = loadDisclosures(warnings: &warnings)

        var definitions: [String: FlagDefinition] = [:]
        var diskOverrides: [String: Bool] = [:]

        // 1. /System/Library/FeatureFlags/Domain/*.plist
        loadDomainDirectory(
            at: paths.systemDomainsURL,
            source: .systemDomain,
            disclosures: disclosures,
            into: &definitions,
            warnings: &warnings
        )

        // 2. /System/Library/FeatureFlags/Unified/Domain/*.plist
        loadDomainDirectory(
            at: paths.unifiedDomainsURL,
            source: .unifiedDomain,
            disclosures: disclosures,
            into: &definitions,
            warnings: &warnings
        )

        // 3. /System/Library/FeatureFlags/Global.plist
        loadGlobalPlist(
            at: paths.globalPlistURL,
            disclosures: disclosures,
            into: &definitions,
            warnings: &warnings
        )

        // 4. /Library/Preferences/FeatureFlags/Domain/*.plist
        loadOverridesDirectory(
            at: paths.overrideDomainsURL,
            into: &diskOverrides,
            warnings: &warnings
        )

        // Merge all known flag keys from definitions and overrides
        let allKeys = Set(definitions.keys).union(diskOverrides.keys)
        var flags: [FeatureFlag] = []
        flags.reserveCapacity(allKeys.count)
        var domainSet: Set<String> = []

        for key in allKeys {
            guard let slashIndex = key.firstIndex(of: "/") else { continue }
            let domain = String(key[..<slashIndex])
            let name = String(key[key.index(after: slashIndex)...])
            domainSet.insert(domain)

            flags.append(
                FeatureFlag(
                    domain: domain,
                    name: name,
                    definition: definitions[key],
                    diskOverride: diskOverrides[key],
                    stagedOverride: .unchanged
                )
            )
        }

        flags.sort {
            if $0.domain != $1.domain {
                return $0.domain.localizedCaseInsensitiveCompare($1.domain) == .orderedAscending
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }

        let sortedDomains = domainSet.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }

        return LoadedFlagCatalog(
            flags: flags,
            domains: sortedDomains,
            disclosuresCount: disclosures.count,
            warnings: warnings
        )
    }

    private func loadDisclosures(warnings: inout [String]) -> [String: Bool] {
        guard FileManager.default.fileExists(atPath: paths.globalDisclosuresURL.path) else {
            return [:]
        }
        guard let dict = readPlistDictionary(at: paths.globalDisclosuresURL, warnings: &warnings) else {
            return [:]
        }

        var result: [String: Bool] = [:]
        for (uuid, rawValue) in dict {
            if let entry = rawValue as? [String: Any], let disclosed = entry["Disclosed"] as? Bool {
                result[uuid] = disclosed
            }
        }
        return result
    }

    private func loadDomainDirectory(
        at directoryURL: URL,
        source: FlagSource,
        disclosures: [String: Bool],
        into definitions: inout [String: FlagDefinition],
        warnings: inout [String]
    ) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directoryURL.path) else { return }

        let urls: [URL]
        do {
            urls = try fm.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        } catch {
            warnings.append("Failed to list \(directoryURL.path): \(error.localizedDescription)")
            return
        }

        for url in urls where url.pathExtension == "plist" {
            let domain = url.deletingPathExtension().lastPathComponent
            guard let dict = readPlistDictionary(at: url, warnings: &warnings) else { continue }

            for (flagName, rawValue) in dict {
                guard let entry = rawValue as? [String: Any] else { continue }
                let key = "\(domain)/\(flagName)"
                var def = definitions[key] ?? FlagDefinition(domain: domain, name: flagName)
                def.sources.insert(source)

                if let enabled = entry["Enabled"] as? Bool {
                    if source == .unifiedDomain {
                        def.unifiedEnabled = enabled
                    } else {
                        def.systemEnabled = enabled
                    }
                }

                if let phaseString = entry["DevelopmentPhase"] as? String {
                    def.developmentPhase = DevelopmentPhase(rawValue: phaseString)
                }

                if let uuid = entry["DisclosureRequired"] as? String {
                    def.disclosureUUID = uuid
                    def.disclosureGranted = disclosures[uuid] ?? false
                }

                for (attrKey, attrVal) in entry {
                    def.rawAttributes["\(source.rawValue).\(attrKey)"] = "\(attrVal)"
                }

                definitions[key] = def
            }
        }
    }

    private func loadGlobalPlist(
        at url: URL,
        disclosures: [String: Bool],
        into definitions: inout [String: FlagDefinition],
        warnings: inout [String]
    ) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        guard let root = readPlistDictionary(at: url, warnings: &warnings) else { return }

        for (domain, domainRaw) in root {
            guard let domainDict = domainRaw as? [String: Any] else { continue }
            for (flagName, flagRaw) in domainDict {
                guard let entry = flagRaw as? [String: Any] else { continue }
                let key = "\(domain)/\(flagName)"
                var def = definitions[key] ?? FlagDefinition(domain: domain, name: flagName)
                def.sources.insert(.global)

                if let enabled = entry["Enabled"] as? Bool {
                    def.globalEnabled = enabled
                }
                if let phaseString = entry["DevelopmentPhase"] as? String, def.developmentPhase == nil {
                    def.developmentPhase = DevelopmentPhase(rawValue: phaseString)
                }
                if let uuid = entry["DisclosureRequired"] as? String, def.disclosureUUID == nil {
                    def.disclosureUUID = uuid
                    def.disclosureGranted = disclosures[uuid] ?? false
                }
                for (attrKey, attrVal) in entry {
                    def.rawAttributes["Global.\(attrKey)"] = "\(attrVal)"
                }
                definitions[key] = def
            }
        }
    }

    private func loadOverridesDirectory(
        at directoryURL: URL,
        into overrides: inout [String: Bool],
        warnings: inout [String]
    ) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directoryURL.path) else { return }

        let urls: [URL]
        do {
            urls = try fm.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        } catch {
            warnings.append("Failed to list overrides at \(directoryURL.path): \(error.localizedDescription)")
            return
        }

        for url in urls where url.pathExtension == "plist" {
            let domain = url.deletingPathExtension().lastPathComponent
            guard let dict = readPlistDictionary(at: url, warnings: &warnings) else { continue }

            for (flagName, rawValue) in dict {
                if let entry = rawValue as? [String: Any], let enabled = entry["Enabled"] as? Bool {
                    overrides["\(domain)/\(flagName)"] = enabled
                }
            }
        }
    }

    private func readPlistDictionary(at url: URL, warnings: inout [String]) -> [String: Any]? {
        do {
            let data = try Data(contentsOf: url)
            let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            return plist as? [String: Any]
        } catch {
            warnings.append("Could not parse \(url.lastPathComponent): \(error.localizedDescription)")
            return nil
        }
    }
}
