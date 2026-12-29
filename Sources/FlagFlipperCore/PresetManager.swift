import Foundation

public enum PresetManager {
    public static func makePreset(
        name: String,
        notes: String = "",
        from flags: [FeatureFlag]
    ) -> FlagPreset {
        var overrides: [String: [String: Bool]] = [:]
        for flag in flags {
            if let value = flag.targetOverride {
                overrides[flag.domain, default: [:]][flag.name] = value
            }
        }
        return FlagPreset(
            name: name,
            notes: notes,
            overrides: overrides
        )
    }

    public static func encode(_ preset: FlagPreset) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(preset)
    }

    public static func decode(from data: Data) throws -> FlagPreset {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(FlagPreset.self, from: data)
    }
}
