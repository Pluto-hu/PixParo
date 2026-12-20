import Foundation

enum AdjustmentSessionPersistence {
    private static let valuesKey = "comparison.adjustments.autosave"

    static func loadValues(from defaults: UserDefaults? = .standard) -> ComparisonAdjustmentValues? {
        guard
            let data = defaults?.data(forKey: valuesKey),
            let values = try? JSONDecoder().decode(ComparisonAdjustmentValues.self, from: data)
        else {
            return nil
        }

        return values
    }

    static func saveValues(_ values: ComparisonAdjustmentValues, to defaults: UserDefaults? = .standard) {
        do {
            let data = try JSONEncoder().encode(values)
            defaults?.set(data, forKey: valuesKey)
        } catch {
            print("[AdjustmentSessionPersistence] Failed to encode adjustment values: \(error)")
        }
    }
}
