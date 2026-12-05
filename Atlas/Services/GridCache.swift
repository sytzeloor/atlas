import Foundation

/// Keeps the raw answers for the world temperature and wind grids on disk while they are fresh, so opening
/// the app again (or switching back to a layer) doesn't ask Open-Meteo for hundreds of points once more.
/// Open-Meteo counts each point of a request against its free daily allowance.
struct GridCache: Sendable {
    let directory: URL

    static let standard = GridCache(directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("grids", isDirectory: true))

    private func url(_ name: String) -> URL { directory.appendingPathComponent("\(name).json") }

    /// The kept answer and when it was fetched, if it is younger than `maxAge`.
    func load(_ name: String, maxAge: TimeInterval, now: Date = .now) -> (data: Data, fetchedAt: Date)? {
        let u = url(name)
        guard let at = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date,
              now.timeIntervalSince(at) < maxAge, now.timeIntervalSince(at) >= -60,
              let data = try? Data(contentsOf: u) else { return nil }
        return (data, at)
    }

    func save(_ data: Data, as name: String, at date: Date = .now) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let u = url(name)
        guard (try? data.write(to: u, options: .atomic)) != nil else { return }
        try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: u.path)
    }

    /// The kept answer while fresh; otherwise fetch, and keep what parses.
    func value<T>(_ name: String, maxAge: TimeInterval, now: Date = .now,
                  fetch: () async throws -> Data, parse: (Data) throws -> T) async throws -> T {
        if let kept = load(name, maxAge: maxAge, now: now), let value = try? parse(kept.data) { return value }
        let data = try await fetch()
        let value = try parse(data)
        save(data, as: name, at: now)
        return value
    }
}
