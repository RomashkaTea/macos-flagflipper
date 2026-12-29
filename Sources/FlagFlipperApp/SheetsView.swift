import AppKit
import FlagFlipperCore
import SwiftUI
import UniformTypeIdentifiers

struct DiffApplySheet: View {
    @Bindable var viewModel: FlagFlipperViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var showShellPreview = false
    @State private var copiedScript = false

    private var changesByDomain: [(domain: String, changes: [PendingChange])] {
        let grouped = Dictionary(grouping: viewModel.pendingChanges, by: \.domain)
        return grouped.keys.sorted().map { domain in
            (domain, (grouped[domain] ?? []).sorted { $0.name < $1.name })
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Review & Apply Overrides")
                        .font(.title2.weight(.semibold))
                    Text("Writes to /Library/Preferences/FeatureFlags/Domain/ with administrator privileges.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(18)

            Divider()

            List {
                ForEach(changesByDomain, id: \.domain) { group in
                    Section("\(group.domain).plist") {
                        ForEach(group.changes) { change in
                            HStack {
                                Text(change.name)
                                    .font(.system(.body, design: .monospaced))
                                Spacer()
                                Text(change.summaryText)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .frame(minHeight: 220)

            DisclosureGroup("Terminal `sudo` Script Preview", isExpanded: $showShellPreview) {
                let script = OverrideApplier.previewShellCommands(for: viewModel.pendingChanges)
                VStack(alignment: .trailing, spacing: 6) {
                    ScrollView {
                        Text(script)
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(8)
                    }
                    .frame(height: 110)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))

                    Button(copiedScript ? "Copied!" : "Copy Script") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(script, forType: .string)
                        copiedScript = true
                    }
                    .controlSize(.small)
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

            Divider()

            HStack {
                Button("Discard All", role: .destructive) {
                    viewModel.discardAllPendingChanges()
                    dismiss()
                }

                Spacer()

                if viewModel.isApplying {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.trailing, 8)
                }

                Button("Apply with Admin Privileges") {
                    Task {
                        let applied = await viewModel.applyPendingChanges()
                        if applied {
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.pendingChanges.isEmpty || viewModel.isApplying)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 640, height: 500)
    }
}

struct AddCustomFlagSheet: View {
    @Bindable var viewModel: FlagFlipperViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var domain: String = ""
    @State private var flagName: String = ""
    @State private var enabled: Bool = true

    private var isValid: Bool {
        let trimmedDomain = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedFlag = flagName.trimmingCharacters(in: .whitespacesAndNewlines)
        return OverrideApplier.isValidDomainName(trimmedDomain) && !trimmedFlag.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add Custom Feature Flag")
                        .font(.title3.weight(.semibold))
                    Text("Stage an override for any domain/flag, even if unlisted in /System/Library/FeatureFlags.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(18)

            Divider()

            Form {
                TextField("Domain (e.g. AppKit, SwiftUI, SpringBoard)", text: $domain)
                TextField("Flag Name (e.g. VisualIntelligence)", text: $flagName)
                Toggle("Enabled", isOn: $enabled)

                if !viewModel.allDomainNames.isEmpty {
                    Picker("Or pick existing domain", selection: $domain) {
                        Text("— Custom —").tag("")
                        ForEach(viewModel.allDomainNames, id: \.self) { existing in
                            Text(existing).tag(existing)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Stage Flag") {
                    viewModel.addCustomFlag(domain: domain, name: flagName, enabled: enabled)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!isValid)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 480, height: 340)
        .onAppear {
            if case .domain(let selectedDomain) = viewModel.sidebarSelection {
                domain = selectedDomain
            }
        }
    }
}

struct PresetExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    let preset: FlagPreset

    init(preset: FlagPreset) {
        self.preset = preset
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.preset = try PresetManager.decode(from: data)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = try PresetManager.encode(preset)
        return FileWrapper(regularFileWithContents: data)
    }
}
