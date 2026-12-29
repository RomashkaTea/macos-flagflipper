import FlagFlipperCore
import Foundation
import Testing

@Suite("FlagFlipperCore Tests")
struct FlagFlipperCoreTests {
    private func makeTempFixture() throws -> (root: URL, paths: FeatureFlagPaths) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("flagflipper-tests-\(UUID().uuidString)")
        let sysDomain = root.appendingPathComponent("System/Domain")
        let unifiedDomain = root.appendingPathComponent("System/Unified/Domain")
        let globalPlist = root.appendingPathComponent("System/Global.plist")
        let globalDisclosures = root.appendingPathComponent("System/GlobalDisclosures.plist")
        let overrideDomain = root.appendingPathComponent("Overrides/Domain")

        try fm.createDirectory(at: sysDomain, withIntermediateDirectories: true)
        try fm.createDirectory(at: unifiedDomain, withIntermediateDirectories: true)
        try fm.createDirectory(at: overrideDomain, withIntermediateDirectories: true)

        try writePlist([
            "FeatureOn": ["DevelopmentPhase": "FeatureComplete"],
            "FeatureDev": ["DevelopmentPhase": "UnderDevelopment"],
            "ExplicitOff": ["Enabled": false],
            "GatedFlag": [
                "DevelopmentPhase": "FeatureComplete",
                "DisclosureRequired": "11111111-1111-1111-1111-111111111111"
            ],
            "DisclosedFlag": [
                "DevelopmentPhase": "FeatureComplete",
                "DisclosureRequired": "22222222-2222-2222-2222-222222222222"
            ]
        ], to: sysDomain.appendingPathComponent("AppKit.plist"))

        try writePlist([
            "UnifiedOne": ["Enabled": true]
        ], to: unifiedDomain.appendingPathComponent("StoreKit.plist"))

        try writePlist([
            "AppKit": [
                "ExplicitOff": ["Enabled": true]
            ]
        ], to: globalPlist)

        try writePlist([
            "11111111-1111-1111-1111-111111111111": ["Disclosed": false],
            "22222222-2222-2222-2222-222222222222": ["Disclosed": true]
        ], to: globalDisclosures)

        try writePlist([
            "FeatureOn": ["Enabled": false],
            "HiddenSecretFlag": ["Enabled": true]
        ], to: overrideDomain.appendingPathComponent("AppKit.plist"))

        let paths = FeatureFlagPaths(
            systemDomainsURL: sysDomain,
            unifiedDomainsURL: unifiedDomain,
            globalPlistURL: globalPlist,
            globalDisclosuresURL: globalDisclosures,
            overrideDomainsURL: overrideDomain
        )
        return (root, paths)
    }

    private func writePlist(_ dict: [String: Any], to url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        try data.write(to: url, options: .atomic)
    }

    @Test("Loads and resolves system defaults, disclosures, global, unified, and custom overrides")
    func loadAndResolve() throws {
        let (root, paths) = try makeTempFixture()
        defer { try? FileManager.default.removeItem(at: root) }

        let catalog = FeatureFlagLoader(paths: paths).loadAll()
        #expect(catalog.warnings.isEmpty)
        #expect(catalog.disclosuresCount == 2)
        #expect(catalog.domains == ["AppKit", "StoreKit"])

        let byID = Dictionary(uniqueKeysWithValues: catalog.flags.map { ($0.id, $0) })

        let featureOn = try #require(byID["AppKit/FeatureOn"])
        #expect(featureOn.defaultEffectiveState == true)
        #expect(featureOn.diskOverride == false)
        #expect(featureOn.effectiveState == false)

        let featureDev = try #require(byID["AppKit/FeatureDev"])
        #expect(featureDev.defaultEffectiveState == false)
        #expect(featureDev.diskOverride == nil)

        let explicitOff = try #require(byID["AppKit/ExplicitOff"])
        #expect(explicitOff.defaultEffectiveState == true) // Global.plist overrides system domain

        let gated = try #require(byID["AppKit/GatedFlag"])
        #expect(gated.isDisclosureGated == true)
        #expect(gated.defaultEffectiveState == false)

        let disclosed = try #require(byID["AppKit/DisclosedFlag"])
        #expect(disclosed.defaultEffectiveState == true)

        let custom = try #require(byID["AppKit/HiddenSecretFlag"])
        #expect(custom.isCustomFlag == true)
        #expect(custom.effectiveState == true)

        let unified = try #require(byID["StoreKit/UnifiedOne"])
        #expect(unified.isUnified == true)
        #expect(unified.defaultEffectiveState == true)
    }

    @Test("OverrideApplier preserves untouched keys and deletes empty domain plist")
    func overrideApplierPreservesAndCleansUp() throws {
        let (root, paths) = try makeTempFixture()
        defer { try? FileManager.default.removeItem(at: root) }

        // Remove FeatureOn, keep HiddenSecretFlag untouched, add NewFlag
        let plan1 = try OverrideApplier.buildPlan(
            changes: [
                PendingChange(domain: "AppKit", name: "FeatureOn", previousOverride: false, newOverride: nil, defaultState: true),
                PendingChange(domain: "AppKit", name: "NewFlag", previousOverride: nil, newOverride: true, defaultState: nil)
            ],
            overrideDomainsURL: paths.overrideDomainsURL
        )
        try OverrideApplier.applyDirectly(plan: plan1)

        let reloaded1 = FeatureFlagLoader(paths: paths).loadAll()
        let map1 = Dictionary(uniqueKeysWithValues: reloaded1.flags.map { ($0.id, $0) })
        #expect(map1["AppKit/FeatureOn"]?.diskOverride == nil)
        #expect(map1["AppKit/HiddenSecretFlag"]?.diskOverride == true)
        #expect(map1["AppKit/NewFlag"]?.diskOverride == true)

        // Now remove remaining overrides in AppKit -> AppKit.plist should be deleted
        let plan2 = try OverrideApplier.buildPlan(
            changes: [
                PendingChange(domain: "AppKit", name: "HiddenSecretFlag", previousOverride: true, newOverride: nil, defaultState: nil),
                PendingChange(domain: "AppKit", name: "NewFlag", previousOverride: true, newOverride: nil, defaultState: nil)
            ],
            overrideDomainsURL: paths.overrideDomainsURL
        )
        try OverrideApplier.applyDirectly(plan: plan2)

        let appKitOverridePath = paths.overrideDomainsURL.appendingPathComponent("AppKit.plist").path
        #expect(!FileManager.default.fileExists(atPath: appKitOverridePath))
    }

    @Test("Rejects path-traversal domain names")
    func rejectsInvalidDomainName() {
        #expect(!OverrideApplier.isValidDomainName("../evil"))
        #expect(!OverrideApplier.isValidDomainName("a/b"))
        #expect(!OverrideApplier.isValidDomainName(""))
        #expect(OverrideApplier.isValidDomainName("AppKit"))
    }

    @Test("Preset encode/decode round-trip")
    func presetRoundTrip() throws {
        let flags = [
            FeatureFlag(domain: "AppKit", name: "Glade", diskOverride: false, stagedOverride: .unchanged),
            FeatureFlag(domain: "SwiftUI", name: "Secret", diskOverride: nil, stagedOverride: .set(true))
        ]
        let preset = PresetManager.makePreset(name: "Test Preset", notes: "Hello", from: flags)
        let data = try PresetManager.encode(preset)
        let decoded = try PresetManager.decode(from: data)

        #expect(decoded.name == "Test Preset")
        #expect(decoded.totalOverrideCount == 2)
        #expect(decoded.overrides["AppKit"]?["Glade"] == false)
        #expect(decoded.overrides["SwiftUI"]?["Secret"] == true)
    }

    @Test("Live macOS system FeatureFlags load cleanly")
    func liveSystemSmokeTest() {
        let catalog = FeatureFlagLoader(paths: .systemDefault).loadAll()
        #expect(catalog.domains.count > 100)
        #expect(catalog.flags.count > 500)
    }
}
