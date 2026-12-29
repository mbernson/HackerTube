//
//  SubtitledAsset.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 28/12/2026.
//

import AVFoundation
import MediaCCCApi

/// A remote MP4 video that is streamed with subtitle tracks added to it, so they show up in the native player.
///
/// The asset's header comes from memory. All other requests are passed on to the server, at an adjusted position.
nonisolated final class SubtitledAsset: Sendable {
    enum LoadingError: Error {
        case noSubtitles
        case unexpectedResponse
        case unsupportedLayout
    }

    let asset: AVURLAsset
    /// `AVAssetResourceLoader` doesn't retain its delegate, so this object has to outlive playback.
    private let loader: ResourceLoader

    /// How to retry the requests that have to finish before playback can start. That is why there are only a few retries.
    static let defaultRetryPolicy = PlaybackRetryPolicy(delays: [.milliseconds(250), .seconds(1)])

    /// - Parameter subtitles: Recordings of WebVTT or SubRip files.
    init(
        video: Recording, subtitles: [Recording], retryPolicy: PlaybackRetryPolicy = defaultRetryPolicy
    ) async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        async let header = Self.loadHeader(
            of: video.recordingURL, session: session, retryPolicy: retryPolicy)
        let tracks = await Self.loadTracks(subtitles, session: session, retryPolicy: retryPolicy)
        guard !tracks.isEmpty else { throw LoadingError.noSubtitles }

        let original = try await header
        let moov = try MP4SubtitleMuxer.header(
            byAdding: tracks, to: original.moov, at: original.moovOffset)
        let moovEnd = original.moovOffset + original.moov.count
        loader = ResourceLoader(
            // Keep using the mirror that the header came from, instead of being redirected to a random one every time.
            url: original.url,
            originalLength: original.length,
            replacing: original.moovOffset - original.prefix.count..<moovEnd,
            with: original.prefix + moov
        )

        // A scheme that AVFoundation doesn't know makes it use the resource loader.
        guard let url = URL(string: "hackertube-subtitled://video/video.mp4") else {
            throw LoadingError.unsupportedLayout
        }
        asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(loader, queue: loader.queue)
    }

    deinit {
        loader.invalidate()
    }

    private static func loadTracks(
        _ recordings: [Recording], session: URLSession, retryPolicy: PlaybackRetryPolicy
    ) async -> [SubtitleTrack] {
        await withTaskGroup(of: (Int, SubtitleTrack?).self) { group in
            for (index, recording) in recordings.enumerated() {
                group.addTask {
                    guard
                        let (data, response) = try? await load(
                            URLRequest(url: recording.recordingURL), session: session, retryPolicy: retryPolicy),
                        response.statusCode == 200
                    else { return (index, nil) }
                    let cues = SubtitleParser.parse(String(decoding: data, as: UTF8.self))
                    return (index, cues.isEmpty ? nil : SubtitleTrack(language: recording.language, cues: cues))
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
            while let box = MP4SubtitleMuxer.boxHeader(in: chunk, at: offset) {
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

/// Serves the replaced part of the file from memory, and the rest from the server.
///
/// Unchecked, because the mutable state is only accessed on ``queue``.
private nonisolated final class ResourceLoader: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate,
    @unchecked Sendable
{
    let queue = DispatchQueue(label: "SubtitledAsset.ResourceLoader")

    private let url: URL
    private let replacement: Data
    /// The position of the replacement in the resulting file.
    private let replacementRange: Range<Int>
    /// How far everything after the replacement has moved.
    private let shift: Int
    private let length: Int

    private struct Request {
        let loadingRequest: AVAssetResourceLoadingRequest
        let task: URLSessionDataTask
        /// The part to continue with when the task is done.
        let remaining: Range<Int>
    }

    private var requests: [Int: Request] = [:]
    private var session: URLSession?

    init(url: URL, originalLength: Int, replacing range: Range<Int>, with replacement: Data) {
        self.url = url
        self.replacement = replacement
        replacementRange = range.lowerBound..<range.lowerBound + replacement.count
        shift = replacement.count - range.count
        length = originalLength + shift
        super.init()

        let delegateQueue = OperationQueue()
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.underlyingQueue = queue
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: delegateQueue)
    }

    /// Has to be called when done, because the session retains its delegate.
    func invalidate() {
        queue.async {
            self.session?.invalidateAndCancel()
            self.session = nil
        }
    }

    /// Responds with the data in the range, one part at a time.
    private func load(_ range: Range<Int>, for loadingRequest: AVAssetResourceLoadingRequest) {
        var range = range
        if replacementRange.contains(range.lowerBound), !range.isEmpty {
            let part = range.clamped(to: replacementRange)
            let offset = replacementRange.lowerBound
            loadingRequest.dataRequest?.respond(
                with: replacement.subdata(in: part.lowerBound - offset..<part.upperBound - offset))
            range = part.upperBound..<range.upperBound
        }
        guard !range.isEmpty, let session else {
            loadingRequest.finishLoading()
            return
        }

        let isBeforeReplacement = range.lowerBound < replacementRange.lowerBound
        let end = isBeforeReplacement ? min(range.upperBound, replacementRange.lowerBound) : range.upperBound
        let shift = isBeforeReplacement ? 0 : shift
        let task = session.dataTask(
            with: URLRequest(url: url, byteRange: range.lowerBound - shift..<end - shift))
        requests[task.taskIdentifier] = Request(
            loadingRequest: loadingRequest, task: task, remaining: end..<range.upperBound)
        task.resume()
    }

    // MARK: AVAssetResourceLoaderDelegate

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard session != nil else { return false }

        if let information = loadingRequest.contentInformationRequest {
            information.contentType = AVFileType.mp4.rawValue
            information.contentLength = Int64(length)
            information.isByteRangeAccessSupported = true
        }
        guard let dataRequest = loadingRequest.dataRequest else {
            loadingRequest.finishLoading()
            return true
        }

        let start = min(Int(dataRequest.requestedOffset), length)
        let end =
            dataRequest.requestsAllDataToEndOfResource ? length : min(start + dataRequest.requestedLength, length)
        load(start..<end, for: loadingRequest)
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        guard let (identifier, request) = requests.first(where: { $0.value.loadingRequest === loadingRequest })
        else { return }
        requests[identifier] = nil
        request.task.cancel()
    }

    // MARK: URLSessionDataDelegate

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        // Any other response than partial content would be data for the wrong position.
        let isPartialContent = (response as? HTTPURLResponse)?.statusCode == 206
        if !isPartialContent, let request = requests.removeValue(forKey: dataTask.taskIdentifier) {
            // Cancelling the task would otherwise hide that this is a problem with the server.
            request.loadingRequest.finishLoading(with: URLError(.badServerResponse))
        }
        completionHandler(isPartialContent ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        requests[dataTask.taskIdentifier]?.loadingRequest.dataRequest?.respond(with: data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let request = requests.removeValue(forKey: task.taskIdentifier) else { return }
        if let error {
            request.loadingRequest.finishLoading(with: error)
        } else {
            load(request.remaining, for: request.loadingRequest)
        }
    }
}

nonisolated extension URLRequest {
    fileprivate init(url: URL, byteRange: Range<Int>) {
        self.init(url: url)
        setValue("bytes=\(byteRange.lowerBound)-\(byteRange.upperBound - 1)", forHTTPHeaderField: "Range")
    }
}
