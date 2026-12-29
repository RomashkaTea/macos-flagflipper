import FlagFlipperCore
import Foundation
import Observation

enum SidebarSelection: Hashable {
    case all
    case overridden
    case pending
    case custom
    case unified
    case disclosureGated
    case domain(String)

    var title: String {
        switch self {
        case .all: return "All Flags"
        case .overridden: return "Overridden"
        case .pending: return "Pending Changes"
        case .custom: return "Custom Flags"
        case .unified: return "Unified Flags"
        case .disclosureGated: return "Disclosure-Gated"
        case .domain(let name): return name
        }
    }
}

enum StateFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case enabled = "Enabled"
    case disabled = "Disabled"
    case overridden = "Overridden"

    var id: String { rawValue }
}

struct DomainSummary: Identifiable, Hashable {
    let name: String
    let totalCount: Int
    let overriddenCount: Int
    let pendingCount: Int

    var id: String { name }
}

@Observable
@MainActor
final class FlagFlipperViewModel {
    private let loader: FeatureFlagLoader

    var flags: [FeatureFlag] = []
    var disclosuresCount: Int = 0
    var loadWarnings: [String] = []
    var isLoading: Bool = false

    var sidebarSelection: SidebarSelection? = .all
    var domainSearchText: String = ""
    var searchText: String = ""
    var stateFilter: StateFilter = .all
    var selectedFlagID: String?
    var isInspectorPresented: Bool = false

    var isApplying: Bool = false
    var statusBanner: StatusBanner?

    var pendingImportPreset: FlagPreset?

    struct StatusBanner: Identifiable, Equatable {
        let id = UUID()
        let isError: Bool
        let message: String
    }

    init(loader: FeatureFlagLoader = FeatureFlagLoader()) {
        self.loader = loader
    }

    func reload() {
        isLoading = true
        let loader = self.loader
        Task {
            let catalog = await Task.detached(priority: .userInitiated) {
                loader.loadAll()
            }.value
            self.flags = catalog.flags
            self.disclosuresCount = catalog.disclosuresCount
            self.loadWarnings = catalog.warnings
            self.isLoading = false
        }
    }

    var allDomainNames: [String] {
        Array(Set(flags.map(\.domain))).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    var domainSummaries: [DomainSummary] {
        var totals: [String: Int] = [:]
        var overridden: [String: Int] = [:]
        var pending: [String: Int] = [:]

        for flag in flags {
            totals[flag.domain, default: 0] += 1
            if flag.targetOverride != nil {
                overridden[flag.domain, default: 0] += 1
            }
            if flag.hasPendingChange {
                pending[flag.domain, default: 0] += 1
            }
        }

        let query = domainSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return totals.keys
            .filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .map { domain in
                DomainSummary(
                    name: domain,
                    totalCount: totals[domain, default: 0],
                    overriddenCount: overridden[domain, default: 0],
                    pendingCount: pending[domain, default: 0]
                )
            }
    }

    var overriddenCount: Int {
        flags.count { $0.targetOverride != nil }
    }

    var pendingChanges: [PendingChange] {
        flags.compactMap { flag in
            guard flag.hasPendingChange else { return nil }
            return PendingChange(
                domain: flag.domain,
                name: flag.name,
                previousOverride: flag.diskOverride,
                newOverride: flag.targetOverride,
                defaultState: flag.defaultEffectiveState
            )
        }
    }

    var pendingCount: Int {
        flags.count { $0.hasPendingChange }
    }

    var customCount: Int {
        flags.count { $0.isCustomFlag }
    }

    var unifiedCount: Int {
        flags.count { $0.isUnified }
    }

    var disclosureGatedCount: Int {
        flags.count { $0.isDisclosureGated }
    }

    var filteredFlags: [FeatureFlag] {
        let selection = sidebarSelection ?? .all
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        return flags.filter { flag in
            switch selection {
            case .all:
                break
            case .overridden:
                guard flag.targetOverride != nil else { return false }
            case .pending:
                guard flag.hasPendingChange else { return false }
            case .custom:
                guard flag.isCustomFlag else { return false }
            case .unified:
                guard flag.isUnified else { return false }
            case .disclosureGated:
                guard flag.isDisclosureGated else { return false }
            case .domain(let domain):
                guard flag.domain == domain else { return false }
            }

            switch stateFilter {
            case .all:
                break
            case .enabled:
                guard flag.effectiveState == true else { return false }
            case .disabled:
                guard flag.effectiveState == false else { return false }
            case .overridden:
                guard flag.targetOverride != nil else { return false }
            }

            if !query.isEmpty {
                let matchesName = flag.name.localizedCaseInsensitiveContains(query)
                let matchesDomain = flag.domain.localizedCaseInsensitiveContains(query)
                let matchesFull = flag.id.localizedCaseInsensitiveContains(query)
                if !(matchesName || matchesDomain || matchesFull) {
                    return false
                }
            }

            return true
        }
    }

    var selectedFlag: FeatureFlag? {
        guard let id = selectedFlagID else { return nil }
        return flags.first { $0.id == id }
    }

    func setOverride(for flagID: String, enabled: Bool) {
        guard let index = flags.firstIndex(where: { $0.id == flagID }) else { return }
        if flags[index].diskOverride == enabled {
            flags[index].stagedOverride = .unchanged
        } else {
            flags[index].stagedOverride = .set(enabled)
        }
    }

    func resetToDefault(for flagID: String) {
        guard let index = flags.firstIndex(where: { $0.id == flagID }) else { return }
        if flags[index].isCustomFlag && flags[index].diskOverride == nil {
            // Unsaved custom flag: remove completely
            flags.remove(at: index)
            if selectedFlagID == flagID {
                selectedFlagID = nil
            }
            return
        }
        if flags[index].diskOverride == nil {
            flags[index].stagedOverride = .unchanged
        } else {
            flags[index].stagedOverride = .remove
        }
    }

    func addCustomFlag(domain: String, name: String, enabled: Bool) {
        let cleanDomain = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanDomain.isEmpty, !cleanName.isEmpty else { return }

        let id = "\(cleanDomain)/\(cleanName)"
        if let existingIndex = flags.firstIndex(where: { $0.id == id }) {
            setOverride(for: flags[existingIndex].id, enabled: enabled)
            selectedFlagID = id
            sidebarSelection = .domain(cleanDomain)
            return
        }

        let newFlag = FeatureFlag(
            domain: cleanDomain,
            name: cleanName,
            definition: nil,
            diskOverride: nil,
            stagedOverride: .set(enabled)
        )
        flags.append(newFlag)
        flags.sort {
            if $0.domain != $1.domain {
                return $0.domain.localizedCaseInsensitiveCompare($1.domain) == .orderedAscending
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        selectedFlagID = newFlag.id
        sidebarSelection = .domain(cleanDomain)
    }

    func discardAllPendingChanges() {
        flags.removeAll { $0.isCustomFlag && $0.diskOverride == nil }
        for index in flags.indices {
            flags[index].stagedOverride = .unchanged
        }
        statusBanner = nil
    }

    func stageResetAllOverrides() {
        flags.removeAll { $0.isCustomFlag && $0.diskOverride == nil }
        for index in flags.indices {
            if flags[index].diskOverride != nil {
                flags[index].stagedOverride = .remove
            } else {
                flags[index].stagedOverride = .unchanged
            }
        }
        if pendingCount > 0 {
            sidebarSelection = .pending
        }
    }

    func buildPreset(name: String, notes: String) -> FlagPreset {
        PresetManager.makePreset(name: name, notes: notes, from: flags)
    }

    func applyImportedPreset(_ preset: FlagPreset, replaceExisting: Bool) {
        if replaceExisting {
            stageResetAllOverrides()
        }

        var existingIndexByID: [String: Int] = [:]
        for (idx, flag) in flags.enumerated() {
            existingIndexByID[flag.id] = idx
        }

        for (domain, domainFlags) in preset.overrides {
            for (flagName, value) in domainFlags {
                let id = "\(domain)/\(flagName)"
                if let idx = existingIndexByID[id] {
                    if flags[idx].diskOverride == value {
                        flags[idx].stagedOverride = .unchanged
                    } else {
                        flags[idx].stagedOverride = .set(value)
                    }
                } else {
                    let custom = FeatureFlag(
                        domain: domain,
                        name: flagName,
                        definition: nil,
                        diskOverride: nil,
                        stagedOverride: .set(value)
                    )
                    flags.append(custom)
                    existingIndexByID[id] = flags.count - 1
                }
            }
        }

        flags.sort {
            if $0.domain != $1.domain {
                return $0.domain.localizedCaseInsensitiveCompare($1.domain) == .orderedAscending
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }

        statusBanner = StatusBanner(
            isError: false,
            message: "Staged \(preset.totalOverrideCount) override(s) from \"\(preset.name)\". Review & Apply to write to disk."
        )
        if pendingCount > 0 {
            sidebarSelection = .pending
        }
    }

    func applyPendingChanges() async -> Bool {
        let changes = pendingChanges
        guard !changes.isEmpty else { return false }

        isApplying = true
        defer { isApplying = false }

        do {
            let plan = try OverrideApplier.buildPlan(changes: changes, overrideDomainsURL: loader.paths.overrideDomainsURL)
            try await OverrideApplier.applyWithAdminPrivileges(plan: plan)
            reload()
            statusBanner = StatusBanner(
                isError: false,
                message: "Applied \(changes.count) change(s) to /Library/Preferences/FeatureFlags/Domain. Restart affected apps or reboot macOS for changes to take effect."
            )
            return true
        } catch let error as OverrideApplyError {
            if case .userCancelled = error {
                statusBanner = StatusBanner(isError: false, message: "Cancelled — no files were modified.")
            } else {
                statusBanner = StatusBanner(isError: true, message: error.localizedDescription)
            }
            return false
        } catch {
            statusBanner = StatusBanner(isError: true, message: error.localizedDescription)
            return false
        }
    }
}
