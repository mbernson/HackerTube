//
//  ResourceLoader.swift
//  HackerTubePackages
//
//  Created by Mathijs Bernson on 29/12/2026.
//

import Foundation
import AVFoundation

/// Serves the replaced part of the file from memory, and the rest from the server.
///
/// Unchecked, because the mutable state is only accessed on ``queue``.
final class ResourceLoader: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate, @unchecked Sendable
{
    let queue = DispatchQueue(label: "PatchedAsset.ResourceLoader")

    private let url: URL
    private let replacement: Data
    /// The position of the replacement in the resulting file.
    private let replacementRange: Range<Int>
    /// How far everything after the replacement has moved.
    private let shift: Int
    private let length: Int
    /// The new order of the media data, if it has to be changed.
    private let layout: MediaLayout?

    private struct Request {
        let loadingRequest: AVAssetResourceLoadingRequest
        let task: URLSessionDataTask
        /// The part to continue with when the task is done.
        let remaining: Range<Int>
        /// Puts the data in a different order, if needed.
        var reader: MediaLayout.Reader?
    }

    private var requests: [Int: Request] = [:]
    private var session: URLSession?

    /// - Parameter layout: The order that the header expects the media data in, with positions in the original file.
    init(
        url: URL, originalLength: Int, replacing range: Range<Int>, with replacement: Data,
        layout: MediaLayout? = nil
    ) {
        self.url = url
        self.replacement = replacement
        self.layout = layout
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
        var end = isBeforeReplacement ? min(range.upperBound, replacementRange.lowerBound) : range.upperBound
        let shift = isBeforeReplacement ? 0 : shift
        var source = range.lowerBound - shift..<end - shift
        var reader: MediaLayout.Reader?
        if let layout, source.overlaps(layout.range) {
            // The data around the reordered part is loaded separately.
            let isInside = layout.range.contains(source.lowerBound)
            source = source.lowerBound..<min(
                source.upperBound, isInside ? layout.range.upperBound : layout.range.lowerBound)
            end = source.upperBound + shift
            if isInside {
                reader = MediaLayout.Reader(layout: layout, range: source)
                source = layout.sourceRange(for: source)
            }
        }
        let task = session.dataTask(with: URLRequest(url: url, byteRange: source))
        requests[task.taskIdentifier] = Request(
            loadingRequest: loadingRequest, task: task, remaining: end..<range.upperBound, reader: reader)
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
        let data = requests[dataTask.taskIdentifier]?.reader?.append(data) ?? data
        guard !data.isEmpty else { return }
        requests[dataTask.taskIdentifier]?.loadingRequest.dataRequest?.respond(with: data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let request = requests.removeValue(forKey: task.taskIdentifier) else { return }
        if let error {
            request.loadingRequest.finishLoading(with: error)
        } else if let reader = request.reader, !reader.isFinished {
            request.loadingRequest.finishLoading(with: URLError(.networkConnectionLost))
        } else {
            load(request.remaining, for: request.loadingRequest)
        }
    }
}
