import SwiftUI

struct SidebarView: View {
    @Bindable var viewModel: FlagFlipperViewModel

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $viewModel.sidebarSelection) {
                Section("Smart Filters") {
                    SidebarFilterRow(
                        title: "All Flags",
                        systemImage: "flag",
                        count: viewModel.flags.count,
                        tint: .secondary
                    )
                    .tag(SidebarSelection.all)

                    SidebarFilterRow(
                        title: "Overridden",
                        systemImage: "slider.horizontal.3",
                        count: viewModel.overriddenCount,
                        tint: .blue
                    )
                    .tag(SidebarSelection.overridden)

                    SidebarFilterRow(
                        title: "Pending Changes",
                        systemImage: "pencil.circle",
                        count: viewModel.pendingCount,
                        tint: .orange
                    )
                    .tag(SidebarSelection.pending)

                    SidebarFilterRow(
                        title: "Custom Flags",
                        systemImage: "sparkles",
                        count: viewModel.customCount,
                        tint: .purple
                    )
                    .tag(SidebarSelection.custom)

                    SidebarFilterRow(
                        title: "Unified",
                        systemImage: "square.stack.3d.up",
                        count: viewModel.unifiedCount,
                        tint: .teal
                    )
                    .tag(SidebarSelection.unified)

                    SidebarFilterRow(
                        title: "Disclosure-Gated",
                        systemImage: "lock.shield",
                        count: viewModel.disclosureGatedCount,
                        tint: .indigo
                    )
                    .tag(SidebarSelection.disclosureGated)
                }

                Section("Domains (\(viewModel.domainSummaries.count))") {
                    ForEach(viewModel.domainSummaries) { summary in
                        DomainSidebarRow(summary: summary)
                            .tag(SidebarSelection.domain(summary.name))
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                TextField("Filter domains…", text: $viewModel.domainSearchText)
                    .textFieldStyle(.plain)
                    .font(.callout)
                if !viewModel.domainSearchText.isEmpty {
                    Button {
                        viewModel.domainSearchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
        }
    }
}

private struct SidebarFilterRow: View {
    let title: String
    let systemImage: String
    let count: Int
    let tint: Color

    var body: some View {
        HStack {
            Label(title, systemImage: systemImage)
                .foregroundStyle(.primary)
            Spacer()
            if count > 0 {
                Text("\(count)")
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(tint.opacity(0.16), in: Capsule())
                    .foregroundStyle(tint == .secondary ? .secondary : tint)
            }
        }
    }
}

private struct DomainSidebarRow: View {
    let summary: DomainSummary

    var body: some View {
        HStack(spacing: 6) {
            Text(summary.name)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            if summary.pendingCount > 0 {
                Circle()
                    .fill(.orange)
                    .frame(width: 7, height: 7)
                    .help("\(summary.pendingCount) pending change(s)")
            } else if summary.overriddenCount > 0 {
                Circle()
                    .fill(.blue)
                    .frame(width: 7, height: 7)
                    .help("\(summary.overriddenCount) active override(s)")
            }
            Text("\(summary.totalCount)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}
