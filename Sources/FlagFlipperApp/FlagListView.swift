import FlagFlipperCore
import SwiftUI

struct FlagListView: View {
    @Bindable var viewModel: FlagFlipperViewModel

    private var showDomainSubtitle: Bool {
        if case .domain = viewModel.sidebarSelection {
            return false
        }
        return true
    }

    var body: some View {
        VStack(spacing: 0) {
            FilterControlBar(
                searchText: $viewModel.searchText,
                stateFilter: $viewModel.stateFilter,
                resultCount: viewModel.filteredFlags.count
            )

            Divider()

            if viewModel.isLoading {
                ProgressView("Loading macOS FeatureFlags…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.filteredFlags.isEmpty {
                ContentUnavailableView(
                    "No Matching Flags",
                    systemImage: "flag.slash",
                    description: Text("Try clearing your search or changing the active filter.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(viewModel.filteredFlags, selection: $viewModel.selectedFlagID) { flag in
                    FlagRowView(
                        flag: flag,
                        showDomain: showDomainSubtitle,
                        onToggle: { newValue in
                            viewModel.setOverride(for: flag.id, enabled: newValue)
                        },
                        onReset: {
                            viewModel.resetToDefault(for: flag.id)
                        }
                    )
                    .tag(flag.id)
                    .contextMenu {
                        Button("Force Enable (ON)") {
                            viewModel.setOverride(for: flag.id, enabled: true)
                        }
                        Button("Force Disable (OFF)") {
                            viewModel.setOverride(for: flag.id, enabled: false)
                        }
                        if flag.targetOverride != nil {
                            Button("Reset to System Default") {
                                viewModel.resetToDefault(for: flag.id)
                            }
                        }
                        Divider()
                        Button("Copy Flag Identifier (\(flag.id))") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(flag.id, forType: .string)
                        }
                        Button("Inspect Details") {
                            viewModel.selectedFlagID = flag.id
                            viewModel.isInspectorPresented = true
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .onChange(of: viewModel.selectedFlagID) { _, newValue in
                    if newValue != nil && !viewModel.isInspectorPresented {
                        viewModel.isInspectorPresented = true
                    }
                }
            }
        }
    }
}

private struct FilterControlBar: View {
    @Binding var searchText: String
    @Binding var stateFilter: StateFilter
    let resultCount: Int

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search flags or domains…", text: $searchText)
                    .textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))

            Picker("State", selection: $stateFilter) {
                ForEach(StateFilter.allCases) { filter in
                    Text(filter.rawValue).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 320)

            Text("\(resultCount)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 36, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

private struct FlagRowView: View {
    let flag: FeatureFlag
    let showDomain: Bool
    let onToggle: (Bool) -> Void
    let onReset: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(flag.name)
                        .font(.system(.body, design: .monospaced).weight(.medium))
                        .lineLimit(1)

                    if flag.hasPendingChange {
                        FlagBadge(text: "Pending", color: .orange)
                    } else if flag.isOverriddenOnDisk {
                        FlagBadge(text: "Override", color: .blue)
                    }

                    if flag.isCustomFlag {
                        FlagBadge(text: "Custom", color: .purple)
                    }
                    if flag.isUnified {
                        FlagBadge(text: "Unified", color: .teal)
                    }
                    if flag.isDisclosureGated {
                        FlagBadge(
                            text: flag.definition?.disclosureGranted == true ? "Disclosed" : "Locked",
                            color: flag.definition?.disclosureGranted == true ? .indigo : .red
                        )
                    }
                }

                HStack(spacing: 8) {
                    if showDomain {
                        Text(flag.domain)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("·")
                            .foregroundStyle(.quaternary)
                    }
                    Text(flag.defaultExplanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if flag.targetOverride != nil {
                Button {
                    onReset()
                } label: {
                    Image(systemName: "arrow.uturn.backward.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Reset override back to system default")
            }

            Toggle(
                isOn: Binding(
                    get: { flag.effectiveState ?? false },
                    set: { onToggle($0) }
                )
            ) {
                EmptyView()
            }
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
        }
        .padding(.vertical, 3)
    }
}

struct FlagBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }
}
