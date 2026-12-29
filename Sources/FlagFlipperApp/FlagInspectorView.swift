import FlagFlipperCore
import SwiftUI

struct FlagInspectorView: View {
    @Bindable var viewModel: FlagFlipperViewModel

    var body: some View {
        if let flag = viewModel.selectedFlag {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerSection(flag: flag)
                    Divider()
                    controlsSection(flag: flag)
                    Divider()
                    resolutionSection(flag: flag)
                    if let def = flag.definition, !def.rawAttributes.isEmpty {
                        Divider()
                        rawAttributesSection(attributes: def.rawAttributes)
                    }
                }
                .padding(16)
            }
        } else {
            ContentUnavailableView(
                "No Flag Selected",
                systemImage: "flag",
                description: Text("Select a feature flag to inspect its resolution chain and raw plist metadata.")
            )
        }
    }

    @ViewBuilder
    private func headerSection(flag: FeatureFlag) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(flag.domain)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            Text(flag.name)
                .font(.system(.title3, design: .monospaced).weight(.semibold))
                .textSelection(.enabled)

            HStack(spacing: 6) {
                let effective = flag.effectiveState
                Label(
                    effective == true ? "Effective: Enabled" : (effective == false ? "Effective: Disabled" : "Effective: Unknown"),
                    systemImage: effective == true ? "checkmark.circle.fill" : "xmark.circle.fill"
                )
                .font(.callout.weight(.medium))
                .foregroundStyle(effective == true ? .green : .secondary)

                Spacer()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(flag.id, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help("Copy \(flag.id)")
            }
        }
    }

    @ViewBuilder
    private func controlsSection(flag: FeatureFlag) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Override Action")
                .font(.headline)

            HStack(spacing: 8) {
                Button("Force ON") {
                    viewModel.setOverride(for: flag.id, enabled: true)
                }
                .buttonStyle(.borderedProminent)
                .tint(flag.targetOverride == true ? .green : .secondary)

                Button("Force OFF") {
                    viewModel.setOverride(for: flag.id, enabled: false)
                }
                .buttonStyle(.borderedProminent)
                .tint(flag.targetOverride == false ? .red : .secondary)

                Button("Default") {
                    viewModel.resetToDefault(for: flag.id)
                }
                .buttonStyle(.bordered)
                .disabled(flag.targetOverride == nil)
            }
        }
    }

    @ViewBuilder
    private func resolutionSection(flag: FeatureFlag) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Resolution Chain")
                .font(.headline)

            InspectorKeyValueRow(
                label: "Staged Override",
                value: formatOptionalBool(flag.targetOverride, nilLabel: "None"),
                highlight: flag.hasPendingChange ? .orange : nil
            )
            InspectorKeyValueRow(
                label: "Disk Override",
                value: formatOptionalBool(flag.diskOverride, nilLabel: "None"),
                highlight: flag.diskOverride != nil ? .blue : nil
            )
            InspectorKeyValueRow(
                label: "System Default",
                value: formatOptionalBool(flag.defaultEffectiveState, nilLabel: "Unknown"),
                highlight: nil
            )

            if let def = flag.definition {
                if let phase = def.developmentPhase {
                    InspectorKeyValueRow(label: "DevelopmentPhase", value: phase.displayName, highlight: nil)
                }
                if let sysEnabled = def.systemEnabled {
                    InspectorKeyValueRow(label: "System Domain", value: sysEnabled ? "Enabled = true" : "Enabled = false", highlight: nil)
                }
                if let uniEnabled = def.unifiedEnabled {
                    InspectorKeyValueRow(label: "Unified Domain", value: uniEnabled ? "Enabled = true" : "Enabled = false", highlight: nil)
                }
                if let globEnabled = def.globalEnabled {
                    InspectorKeyValueRow(label: "Global.plist", value: globEnabled ? "Enabled = true" : "Enabled = false", highlight: nil)
                }
                if let uuid = def.disclosureUUID {
                    InspectorKeyValueRow(
                        label: "DisclosureRequired",
                        value: "\(uuid) (\(def.disclosureGranted == true ? "Disclosed" : "Not Disclosed"))",
                        highlight: def.disclosureGranted == true ? .indigo : .red
                    )
                }
            }

            Text(flag.defaultExplanation)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
        }
    }

    @ViewBuilder
    private func rawAttributesSection(attributes: [String: String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Raw Plist Metadata")
                .font(.headline)

            ForEach(attributes.keys.sorted(), id: \.self) { key in
                InspectorKeyValueRow(label: key, value: attributes[key] ?? "", highlight: nil)
            }
        }
    }

    private func formatOptionalBool(_ value: Bool?, nilLabel: String) -> String {
        guard let value else { return nilLabel }
        return value ? "ON (true)" : "OFF (false)"
    }
}

private struct InspectorKeyValueRow: View {
    let label: String
    let value: String
    let highlight: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(highlight ?? .primary)
                .textSelection(.enabled)
        }
    }
}
