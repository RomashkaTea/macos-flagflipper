# macos-flagflipper

A native SwiftUI macOS app for browsing, searching, and toggling system feature flags (`os_feature_enabled`).

## Features

- **Full System FeatureFlags Inspection**
  - `/System/Library/FeatureFlags/Domain/*.plist`
  - `/System/Library/FeatureFlags/Unified/Domain/*.plist`
  - `/System/Library/FeatureFlags/Global.plist`
  - `/System/Library/FeatureFlags/GlobalDisclosures.plist`
- **Safe Override Management**
  - Reads and writes overrides in `/Library/Preferences/FeatureFlags/Domain/<Domain>.plist`
  - Preserves untouched keys in existing domain plists and automatically removes empty override files
- **Accurate Default Resolution**
  - Resolves effective flag state across `Staged Override` → `Disk Override` → `DisclosureRequired` → `Global.plist` → `Unified` → `System Domain` → `DevelopmentPhase`
- **Custom & Unlisted Flags**
  - Stage overrides for any arbitrary `Domain/FlagName`, even if not declared in `/System/Library/FeatureFlags`
- **JSON Presets**
  - Export active overrides to `.json`, import with **Merge** or **Replace**, or stage a one-click reset of all overrides
- **Diff Review & Admin Escalation**
  - Review every pending change grouped by domain, inspect/copy the equivalent `sudo` shell script, or apply directly via macOS native administrator authentication (Touch ID / password)

## Requirements

- macOS 15.0 or later
- Swift 6.0+ / Xcode

## Build & Run

```zsh
# Run unit tests
swift test

# Run directly from terminal
swift run FlagFlipperApp

# Build standalone FlagFlipper.app bundle
./scripts/build_app.sh
open build/FlagFlipper.app
```

## Note

After applying changes to `/Library/Preferences/FeatureFlags/Domain/`, restart the affected apps/daemons or reboot macOS for the new flag values to take effect.
