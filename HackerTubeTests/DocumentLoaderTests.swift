//
//  DocumentLoaderTests.swift
//  HackerTubeTests
//
//  Created by Mathijs Bernson on 29/12/2026.
//

import Foundation
import Synchronization
import Testing
import VideoPlayback

@testable import HackerTube
@testable import MediaCCCApi

@MainActor
@Suite struct DocumentLoaderTests {
    static let pdf = Data("%PDF-1.7 example".utf8)
    static let webPage = Data("<html>Not found</html>".utf8)

    /// Every test has its own URL, because the stubbed responses are shared.
    let url = URL(string: "https://example.com/\(UUID().uuidString)/slides.pdf")!
    let loader: DocumentLoader

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        loader = DocumentLoader(
            session: URLSession(configuration: configuration),
            directory: .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory),
            retryPolicy: PlaybackRetryPolicy(delays: [.milliseconds(1), .milliseconds(1)]))
    }

    func makeDocument(filename: String = "slides.pdf") -> Recording {
        PlaybackRetryTests.recording(filename: filename, url: url, mimeType: "application/pdf")
    }

    @Test func `Downloads a document once`() async throws {
        StubURLProtocol.setResponses([(200, Self.pdf)], for: url)
        let file = try await loader.load(makeDocument(), of: .example)
        #expect(file.lastPathComponent == "slides.pdf")
        #expect(try Data(contentsOf: file) == Self.pdf)

        // There is no second response, so this fails if it is requested again.
        #expect(try await loader.load(makeDocument(), of: .example) == file)
    }

    @Test func `Tries again when a mirror fails`() async throws {
        StubURLProtocol.setResponses([(404, Self.webPage), (200, Self.webPage), (200, Self.pdf)], for: url)
        let file = try await loader.load(makeDocument(), of: .example)
        #expect(try Data(contentsOf: file) == Self.pdf)
    }

    @Test func `Does not keep a file that is not a PDF`() async throws {
        StubURLProtocol.setResponses(Array(repeating: (200, Self.webPage), count: 3), for: url)
        await #expect(throws: URLError.self) {
            try await loader.load(makeDocument(), of: .example)
        }

        StubURLProtocol.setResponses([(200, Self.pdf)], for: url)
        let file = try await loader.load(makeDocument(), of: .example)
        #expect(try Data(contentsOf: file) == Self.pdf)
    }

    @Test func `Stays inside its own folder`() async throws {
        StubURLProtocol.setResponses([(200, Self.pdf)], for: url)
        let file = try await loader.load(makeDocument(filename: "../../slides.pdf"), of: .example)
        #expect(file == loader.directory.appending(path: Talk.example.guid).appending(path: "slides.pdf"))
    }
}

/// Answers requests with the given responses, in order. After that, requests fail.
private nonisolated final class StubURLProtocol: URLProtocol {
    typealias Response = (status: Int, body: Data)

    private static let responses = Mutex<[URL: [Response]]>([:])

    static func setResponses(_ newResponses: [Response], for url: URL) {
        responses.withLock { $0[url] = newResponses }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
            let stub = Self.responses.withLock({ responses -> Response? in
                guard responses[url]?.isEmpty == false else { return nil }
                return responses[url]?.removeFirst()
            }),
            let response = HTTPURLResponse(url: url, statusCode: stub.status, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
