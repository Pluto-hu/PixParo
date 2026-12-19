import Foundation

/// Defaults for new comparisons, independent of the selected folders and sample.
struct DatasetBrowsingPreferences: Codable, Equatable {
    var matching: DatasetMatchMode
    var recursive: Bool
    var ignoreExtension: Bool
    var serial: Bool
    var preserveViewport: Bool
    var interval: Double

    init(_ config: DatasetConfiguration) {
        matching = config.matching; recursive = config.recursive
        ignoreExtension = config.ignoreExtension; serial = config.serial
        preserveViewport = config.preserveViewport; interval = config.interval
    }
    func applying(to configuration: DatasetConfiguration = DatasetConfiguration()) -> DatasetConfiguration {
        var config = configuration
        config.matching = matching; config.recursive = recursive
        config.ignoreExtension = ignoreExtension; config.serial = serial
        config.preserveViewport = preserveViewport
        config.interval = interval.isFinite ? min(max(interval, 0.1), 60) : 1
        return config
    }
    static let key = "dataset.browsingPreferences"
    static func load(from defaults: UserDefaults?) -> Self? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
    func save(to defaults: UserDefaults?) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults?.set(data, forKey: Self.key)
    }
}

struct DatasetSidebarSizing: Codable, Equatable, Sendable {
    var tree = 180.0
    var sources = 220.0
    var settings = 180.0
    static let key = "dataset.sidebarSizing"
    static func load(from defaults: UserDefaults? = .standard) -> Self {
        guard let data = defaults?.data(forKey: key),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return value
    }
    func save(to defaults: UserDefaults? = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults?.set(data, forKey: Self.key) }
    }
    /// Fit every section inside the available height, reserving a usable sample list.
    func fitted(height: Double, showsTree: Bool, showsSources: Bool = true,
                showsSettings: Bool = true, showsSamples: Bool = true) -> Self {
        let dividerCount = [showsTree, showsSources, showsSettings].filter { $0 }.count
        let available = max(0, height - Double(dividerCount) * 7)
        let sampleMinimum = showsSamples ? 90.0 : 0
        let sourceMinimum = showsSources ? 90.0 : 0
        let settingMinimum = showsSettings ? 70.0 : 0
        let treeMinimum = showsTree ? 80.0 : 0
        let minimumTotal = sampleMinimum + sourceMinimum + settingMinimum + treeMinimum
        let ratio = min(1, available / max(1, minimumTotal))
        let sampleMin = sampleMinimum * ratio, sourceMin = sourceMinimum * ratio
        let settingMin = settingMinimum * ratio, treeMin = treeMinimum * ratio
        func safe(_ value: Double, fallback: Double) -> Double { value.isFinite ? value : fallback }
        var fit = self
        fit.tree = showsTree ? min(max(safe(tree, fallback: 180), treeMin), max(treeMin, available - sourceMin - settingMin - sampleMin)) : 0
        fit.sources = showsSources ? min(max(safe(sources, fallback: 220), sourceMin), max(sourceMin, available - fit.tree - settingMin - sampleMin)) : 0
        fit.settings = showsSettings ? min(max(safe(settings, fallback: 180), settingMin), max(settingMin, available - fit.tree - fit.sources - sampleMin)) : 0
        return fit
    }
}

/// A drag uses one immutable baseline and a stationary sidebar coordinate system.
struct DatasetSidebarResizeSession {
    enum Section { case tree, sources, settings }
    var baseline: DatasetSidebarSizing
    var originY: Double
    var section: Section

    func sizing(at pointerY: Double, height: Double, showsTree: Bool, showsSources: Bool = true,
                showsSettings: Bool = true, showsSamples: Bool = true) -> DatasetSidebarSizing {
        var next = baseline
        let delta = pointerY.isFinite ? pointerY - originY : 0
        switch section {
        case .tree: next.tree = max(0, baseline.tree + delta)
        case .sources: next.sources = max(0, baseline.sources + delta)
        case .settings: next.settings = max(0, baseline.settings + delta)
        }
        return next.fitted(height: height, showsTree: showsTree, showsSources: showsSources,
                           showsSettings: showsSettings, showsSamples: showsSamples)
    }
}
