//
//  PatchedAsset.swift
//  HackerTubePackages
//
//  Created by Mathijs Bernson on 28/12/2026.
//

import AVFoundation

/// A remote MP4 video that is streamed with a different header than the file on the server.
///
/// This adds subtitle tracks, so they show up in the native player, and repairs files that would play multiple
/// languages at once. It can also change the order of the video and audio data, see ``MediaLayout``. Videos that need
/// none of this are better played directly.
///
/// The asset's header comes from memory. All other requests are passed on to the server, at an adjusted position.
public final class PatchedAsset: Sendable {
    /// A WebVTT or SubRip file to add to the video.
    public struct SubtitleFile: Sendable {
        let url: URL
        /// ISO 639-2 language code, like `deu`.
        let language: String

        public init(url: URL, language: String) {
            self.url = url
            self.language = language
        }
    }

    enum LoadingError: Error {
        case noSubtitles
        case unexpectedResponse
        case unsupportedLayout
    }

    /// The ``AVAsset`` that consumers of this class should use.
    public let asset: AVURLAsset

    /// `AVAssetResourceLoader` doesn't retain its delegate, so this object has to outlive playback.
    private let loader: ResourceLoader

    /// How to retry the requests that have to finish before playback can start. That is why there are only a few retries.
    public static let defaultRetryPolicy = PlaybackRetryPolicy(delays: [.milliseconds(250), .seconds(1)])

    /// - Parameters:
    ///   - subtitles: The files to add. If this is empty, the video is only repaired.
    ///   - groupsChunks: Whether to change the order of the video and audio data, see ``MediaLayout``.
    public init(
        videoURL: URL, subtitles: [SubtitleFile], groupsChunks: Bool = false,
        retryPolicy: PlaybackRetryPolicy = defaultRetryPolicy
    ) async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        async let header = Self.loadHeader(
            of: videoURL, session: session, retryPolicy: retryPolicy)
        let tracks = await Self.loadTracks(subtitles, session: session, retryPolicy: retryPolicy)
        guard !tracks.isEmpty || subtitles.isEmpty else { throw LoadingError.noSubtitles }

        let original = try await header
        var repaired = MP4HeaderEditor.repairingTrackSelection(in: original.moov)
        var layout: MediaLayout?
        if groupsChunks, let grouped = MediaLayout.grouping(repaired) {
            repaired = grouped.moov
            layout = grouped.layout
        }
        let moov =
            subtitles.isEmpty
            ? repaired : try MP4HeaderEditor.header(byAdding: tracks, to: repaired, at: original.moovOffset)
        let moovEnd = original.moovOffset + original.moov.count
        loader = ResourceLoader(
            url: videoURL,
            // Keep using the mirror that the header came from, instead of being redirected to a random one every time.
            mirrorURL: original.url,
            originalLength: original.length,
            replacing: original.moovOffset - original.prefix.count..<moovEnd,
            with: original.prefix + moov,
            layout: layout
        )

        // A scheme that AVFoundation doesn't know makes it use the resource loader.
        guard let url = URL(string: "hackertube-patched://video/video.mp4") else {
            throw LoadingError.unsupportedLayout
        }
        asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(loader, queue: loader.queue)
    }

    deinit {
        loader.invalidate()
    }

    private static func loadTracks(
        _ files: [SubtitleFile], session: URLSession, retryPolicy: PlaybackRetryPolicy
    ) async -> [SubtitleTrack] {
        await withTaskGroup(of: (Int, SubtitleTrack?).self) { group in
            for (index, file) in files.enumerated() {
                group.addTask {
                    guard
                        let (data, response) = try? await load(
                            URLRequest(url: file.url), session: session, retryPolicy: retryPolicy),
                        response.statusCode == 200
                    else { return (index, nil) }
                    let cues = SubtitleParser.parse(String(decoding: data, as: UTF8.self))
                    return (index, cues.isEmpty ? nil : SubtitleTrack(language: file.language, cues: cues))
                }
            }
            return await group.reduce(into: [(Int, SubtitleTrack?)]()) { $0.append($1) }
                .sorted { $0.0 < $1.0 }
                .compactMap(\.1)
        }
    }

    private struct Header {
        let url: URL
        let length: Int
        /// The data right before the `moov` box, as far as it was loaded along with it.
        let prefix: Data
        let moov: Data
        let moovOffset: Int
    }

    /// Finds the `moov` box, which is at the start of nearly all files, but may also come after the media data.
    private static func loadHeader(
        of url: URL, session: URLSession, retryPolicy: PlaybackRetryPolicy
    ) async throws -> Header {
        var chunkStart = 0
        // Every iteration skips a box that is too large to load, which should only be the media data.
        for _ in 0..<5 {
            let (chunk, response) = try await load(
                chunkStart..<chunkStart + 65_536, of: url, session: session, retryPolicy: retryPolicy)
            guard let resolvedURL = response.url,
                let length = response.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last
                    .flatMap({ Int($0) })
            else { throw LoadingError.unexpectedResponse }

            var offset = 0
            while let box = MP4HeaderEditor.boxHeader(in: chunk, at: offset) {
                let end = offset + box.size
                guard chunkStart + end <= length else { throw LoadingError.unsupportedLayout }
                if box.type == "moov" {
                    guard box.size <= 50_000_000 else { throw LoadingError.unsupportedLayout }
                    var moov = Data(chunk[offset..<min(end, chunk.count)])
                    if end > chunk.count {
                        let rest = chunkStart + chunk.count..<chunkStart + end
                        moov.append(
                            try await load(rest, of: url, session: session, retryPolicy: retryPolicy).0)
                        guard moov.count == box.size else { throw LoadingError.unexpectedResponse }
                    }
                    return Header(
                        url: resolvedURL, length: length, prefix: Data(chunk[..<offset]), moov: moov,
                        moovOffset: chunkStart + offset)
                }
                offset = end
            }
            chunkStart += offset
            guard offset > 0, chunkStart < length else { break }
        }
        throw LoadingError.unsupportedLayout
    }

    private static func load(
        _ range: Range<Int>, of url: URL, session: URLSession, retryPolicy: PlaybackRetryPolicy
    ) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await load(
            URLRequest(url: url, byteRange: range), session: session, retryPolicy: retryPolicy)
        guard response.statusCode == 206,
            // The range may extend past the end of the file.
            !data.isEmpty, data.count <= range.count
        else { throw LoadingError.unexpectedResponse }
        return (data, response)
    }

    /// Every attempt is made to the CDN, which can redirect it to a different mirror than the one that failed.
    private static func load(
        _ request: URLRequest, session: URLSession, retryPolicy: PlaybackRetryPolicy
    ) async throws -> (Data, HTTPURLResponse) {
        var retries = 0
        while true {
            do {
                return try await load(request, session: session)
            } catch {
                guard let delay = retryPolicy.delay(afterFailure: error, previousRetries: retries) else { throw error }
                retries += 1
                try await Task.sleep(for: delay)
            }
        }
    }

    private static func load(_ request: URLRequest, session: URLSession) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw LoadingError.unexpectedResponse }
        // Some mirrors don't have all files.
        guard response.statusCode != 404 else { throw URLError(.fileDoesNotExist) }
        guard response.statusCode < 500 else { throw URLError(.badServerResponse) }
        return (data, response)
    }
}
