import AppKit
import FlagFlipperCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct FlagFlipperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var viewModel = FlagFlipperViewModel()

    var body: some Scene {
        WindowGroup("FlagFlipper") {
            ContentView(viewModel: viewModel)
                .frame(minWidth: 960, minHeight: 620)
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Flags") {
                Button("Reload from Disk") {
                    viewModel.reload()
                }
                .keyboardShortcut("r", modifiers: [.command])

                Divider()

                Button("Discard Pending Changes") {
                    viewModel.discardAllPendingChanges()
                }
                .disabled(viewModel.pendingCount == 0)

                Button("Stage Reset All Overrides") {
                    viewModel.stageResetAllOverrides()
                }
                .disabled(viewModel.overriddenCount == 0)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

struct ContentView: View {
    @Bindable var viewModel: FlagFlipperViewModel

    @State private var isShowingDiffSheet = false
    @State private var isShowingAddCustomSheet = false
    @State private var isShowingExportSheet = false
    @State private var isShowingImportPicker = false
    @State private var isShowingImportStrategyAlert = false
    @State private var exportDocument: PresetExportDocument?

    var body: some View {
        NavigationSplitView {
            SidebarView(viewModel: viewModel)
                .navigationSplitViewColumnWidth(min: 230, ideal: 260, max: 340)
        } detail: {
            VStack(spacing: 0) {
                if let banner = viewModel.statusBanner {
                    StatusBannerBar(banner: banner) {
                        viewModel.statusBanner = nil
                    }
                }

                FlagListView(viewModel: viewModel)
            }
            .inspector(isPresented: $viewModel.isInspectorPresented) {
                FlagInspectorView(viewModel: viewModel)
                    .inspectorColumnWidth(min: 290, ideal: 340, max: 440)
            }
        }
        .navigationTitle(viewModel.sidebarSelection?.title ?? "FlagFlipper")
        .navigationSubtitle("\(viewModel.filteredFlags.count) of \(viewModel.flags.count) flags")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    isShowingAddCustomSheet = true
                } label: {
                    Label("Add Flag", systemImage: "plus")
                }
                .help("Add a custom or unlisted feature flag override")

                Menu {
                    Button {
                        let preset = viewModel.buildPreset(
                            name: "FlagFlipper Preset",
                            notes: "Exported from macOS FlagFlipper"
                        )
                        exportDocument = PresetExportDocument(preset: preset)
                        isShowingExportSheet = true
                    } label: {
                        Label("Export Overrides Preset…", systemImage: "square.and.arrow.up")
                    }
                    .disabled(viewModel.overriddenCount == 0)

                    Button {
                        isShowingImportPicker = true
                    } label: {
                        Label("Import Preset…", systemImage: "square.and.arrow.down")
                    }

                    Divider()

                    Button(role: .destructive) {
                        viewModel.stageResetAllOverrides()
                    } label: {
                        Label("Stage Reset All Overrides", systemImage: "arrow.counterclockwise")
                    }
                    .disabled(viewModel.overriddenCount == 0)
                } label: {
                    Label("Presets", systemImage: "tray.full")
                }
                .help("Export/Import JSON presets or reset all overrides")

                Button {
                    viewModel.reload()
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
                .help("Reload flags from /System/Library/FeatureFlags and /Library/Preferences/FeatureFlags")

                Button {
                    isShowingDiffSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.shield")
                        Text(viewModel.pendingCount > 0 ? "Review & Apply (\(viewModel.pendingCount))" : "Review")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(viewModel.pendingCount > 0 ? .accentColor : .secondary)
                .disabled(viewModel.pendingCount == 0)

                Button {
                    viewModel.isInspectorPresented.toggle()
                } label: {
                    Label("Inspector", systemImage: "sidebar.trailing")
                }
                .help("Toggle flag details inspector")
            }
        }
        .task {
            if viewModel.flags.isEmpty {
                viewModel.reload()
            }
        }
        .sheet(isPresented: $isShowingDiffSheet) {
            DiffApplySheet(viewModel: viewModel)
        }
        .sheet(isPresented: $isShowingAddCustomSheet) {
            AddCustomFlagSheet(viewModel: viewModel)
        }
        .fileExporter(
            isPresented: $isShowingExportSheet,
            document: exportDocument,
            contentType: .json,
            defaultFilename: "flagflipper-preset.json"
        ) { result in
            switch result {
            case .success(let url):
                viewModel.statusBanner = .init(isError: false, message: "Exported preset to \(url.lastPathComponent)")
            case .failure(let error):
                viewModel.statusBanner = .init(isError: true, message: "Export failed: \(error.localizedDescription)")
            }
        }
        .fileImporter(
            isPresented: $isShowingImportPicker,
            allowedContentTypes: [.json]
        ) { result in
            switch result {
            case .success(let url):
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    let preset = try PresetManager.decode(from: data)
                    viewModel.pendingImportPreset = preset
                    isShowingImportStrategyAlert = true
                } catch {
                    viewModel.statusBanner = .init(isError: true, message: "Failed to read preset: \(error.localizedDescription)")
                }
            case .failure(let error):
                viewModel.statusBanner = .init(isError: true, message: "Import failed: \(error.localizedDescription)")
            }
        }
        .alert(
            "Import Preset",
            isPresented: $isShowingImportStrategyAlert,
            presenting: viewModel.pendingImportPreset
        ) { preset in
            Button("Merge with Current Overrides") {
                viewModel.applyImportedPreset(preset, replaceExisting: false)
                viewModel.pendingImportPreset = nil
            }
            Button("Replace All Overrides", role: .destructive) {
                viewModel.applyImportedPreset(preset, replaceExisting: true)
                viewModel.pendingImportPreset = nil
            }
            Button("Cancel", role: .cancel) {
                viewModel.pendingImportPreset = nil
            }
        } message: { preset in
            Text("Preset \"\(preset.name)\" contains \(preset.totalOverrideCount) flag override(s) across \(preset.overrides.count) domain(s). How would you like to stage them?")
        }
    }
}

struct StatusBannerBar: View {
    let banner: FlagFlipperViewModel.StatusBanner
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .foregroundStyle(banner.isError ? .red : .accentColor)
            Text(banner.message)
                .font(.callout)
                .lineLimit(2)
            Spacer()
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(banner.isError ? Color.red.opacity(0.12) : Color.accentColor.opacity(0.10))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }
}
