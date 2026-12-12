//
//  VideoAnalysisStore.swift
//  Omlx1
//
//  Persists on-device VideoAnalysis results as JSON next to the movie
//  files ("files-as-data": Documents/Analyses/<movie-uuid>.json).
//

import Foundation

/// Reads and writes `VideoAnalysis` JSON files in Documents/Analyses.
struct VideoAnalysisStore {
    enum StoreError: LocalizedError {
        case cannotCreateDirectory

        var errorDescription: String? {
            switch self {
            case .cannotCreateDirectory:
                return "Couldn't create the analysis folder."
            }
        }
    }

    private static let decoder = JSONDecoder()
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        return encoder
    }()

    /// Directory holding analysis JSON files, created on demand.
    static func analysesDirectory() throws -> URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let directory = documents.appendingPathComponent("Analyses", isDirectory: true)
        if !FileManager.default.fileExists(atPath: directory.path) {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                throw StoreError.cannotCreateDirectory
            }
        }
        return directory
    }

    /// File URL for a movie's analysis, whether or not it exists yet.
    static func fileURL(for movie: Movie) -> URL {
        analysesDirectoryIncludingFailure()
            .appendingPathComponent("\(movie.id.uuidString).json")
    }

    private static func analysesDirectoryIncludingFailure() -> URL {
        (try? analysesDirectory()) ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Loads the stored analysis for `movie`, if present and valid.
    static func load(for movie: Movie) -> VideoAnalysis? {
        let url = fileURL(for: movie)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(VideoAnalysis.self, from: data)
    }

    /// Saves `analysis` for `movie`. Throws only on write failure.
    static func save(_ analysis: VideoAnalysis, for movie: Movie) throws {
        let url = fileURL(for: movie)
        let data = try encoder.encode(analysis)
        try data.write(to: url, options: .atomic)
    }

    /// Deletes the stored analysis for `movie`, if any.
    static func delete(for movie: Movie) {
        try? FileManager.default.removeItem(at: fileURL(for: movie))
    }
}
