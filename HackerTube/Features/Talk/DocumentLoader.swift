//
//  DocumentLoader.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 29/12/2026.
//

import Foundation
import MediaCCCApi
import VideoPlayback

/// Downloads the PDF files of talks, because Quick Look can only show local files.
struct DocumentLoader {
    var session: URLSession = .shared
    /// The system can clear this when it needs space.
    var directory = URL.cachesDirectory.appending(path: "Documents", directoryHint: .isDirectory)
    var retryPolicy = PlaybackRetryPolicy(delays: [.milliseconds(250), .seconds(1)])

    /// Returns the location of the downloaded file. It is only downloaded the first time.
    func load(_ document: Recording, of talk: Talk) async throws -> URL {
        // The names come from the API, so make sure that they can't point to another folder.
        let folder = directory.appending(
            path: (talk.guid as NSString).lastPathComponent, directoryHint: .isDirectory)
        let destination = folder.appending(
            path: (document.filename as NSString).lastPathComponent, directoryHint: .notDirectory)
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: destination.path(percentEncoded: false)) {
            return destination
        }

        let download = try await downloadWithRetries(document.recordingURL)
        defer { try? fileManager.removeItem(at: download) }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try fileManager.moveItem(at: download, to: destination)
        return destination
    }

    /// Every attempt is made to the CDN, which can redirect it to a different mirror than the one that failed.
    private func downloadWithRetries(_ url: URL) async throws -> URL {
        var retries = 0
        while true {
            do {
                return try await download(url)
            } catch {
                guard let delay = retryPolicy.delay(afterFailure: error, previousRetries: retries) else { throw error }
                retries += 1
                try await Task.sleep(for: delay)
            }
        }
    }

    private func download(_ url: URL) async throws -> URL {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        let (file, response) = try await session.download(for: request)
        // Some mirrors don't have all files, or answer with a web page.
        guard (response as? HTTPURLResponse)?.statusCode == 200, try isPDF(file) else {
            try? FileManager.default.removeItem(at: file)
            throw URLError(.badServerResponse)
        }
        return file
    }

    private func isPDF(_ file: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let signature = Data("%PDF-".utf8)
        return try handle.read(upToCount: signature.count) == signature
    }
}
