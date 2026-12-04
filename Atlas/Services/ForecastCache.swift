import Foundation

/// Keeps the last forecast answer for each place on disk, so the app opens with weather
/// even before the network answers, or without one.
struct ForecastCache: Sendable {
    let directory: URL

    static let standard = ForecastCache(directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Forecasts", isDirectory: true))

    private func file(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".json") }

    func save(_ data: Data, for id: UUID, at date: Date = Date()) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = file(id)
        guard (try? data.write(to: url, options: .atomic)) != nil else { return }
        try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    /// The stored answer and when it was fetched; nil when there is none or it is over two days old.
    func load(_ id: UUID, now: Date = Date()) -> (data: Data, fetchedAt: Date)? {
        let url = file(id)
        guard let data = try? Data(contentsOf: url),
              let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
              now.timeIntervalSince(date) < 2 * 86400 else { return nil }
        return (data, date)
    }

    func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: file(id))
    }
}
