//
//  SubtitleTests.swift
//  HackerTubeTests
//
//  Created by Mathijs Bernson on 28/12/2026.
//

import AVFoundation
import Foundation
import Testing

@testable import HackerTube

@Suite struct SubtitleParserTests {
    @Test func `Parses WebVTT`() {
        let vtt = """
            WEBVTT This file was generated

            NOTE A comment

            intro
            00:01.500 --> 00:02.000 align:start
            <v LJ>Hallo &amp; <i>willkommen</i>

            01:00:00.000 --> 01:00:01.250
            First line
            Second line
            """
        let expected = [
            SubtitleCue(start: 1500, end: 2000, text: "Hallo & willkommen"),
            SubtitleCue(start: 3_600_000, end: 3_601_250, text: "First line\nSecond line"),
        ]
        #expect(SubtitleParser.parse(vtt) == expected)
        #expect(SubtitleParser.parse(vtt.replacingOccurrences(of: "\n", with: "\r\n")) == expected)
    }

    @Test func `Parses SubRip`() {
        let srt = """
            1
            00:00:01,500 --> 00:00:02,000
            <i>Hallo</i> & willkommen

            2
            00:00:03,000 --> 00:00:04,000

            3
            00:00:05,000 --> 00:00:06,000

            Text after an empty line
            1984

            4
            01:00:00,000 --> 01:00:01,250
            It ends with <CR><LF>
            """
        let expected = [
            SubtitleCue(start: 1500, end: 2000, text: "Hallo & willkommen"),
            SubtitleCue(start: 5000, end: 6000, text: "Text after an empty line\n1984"),
            SubtitleCue(start: 3_600_000, end: 3_601_250, text: "It ends with <CR><LF>"),
        ]
        #expect(SubtitleParser.parse(srt) == expected)
        #expect(SubtitleParser.parse("\u{feff}" + srt.replacingOccurrences(of: "\n", with: "\r\n")) == expected)
    }

    @Test(arguments: ["", "WEBVTT", "WEBVTT\n\nx --> y\ntext", "WEBVTT\n\n00:02.000 --> 00:01.000\ntext"])
    func `Skips invalid cues`(vtt: String) {
        #expect(SubtitleParser.parse(vtt).isEmpty)
    }
}

@Suite struct MP4SubtitleMuxerTests {
    @Test func `Samples cover the whole duration`() {
        let samples = MP4SubtitleMuxer.Samples(
            cues: [
                SubtitleCue(start: 100, end: 300, text: "a"),
                SubtitleCue(start: 200, end: 400, text: "b"),
                SubtitleCue(start: 900, end: 2000, text: "c"),
            ], duration: 1000)
        // Nothing, "a", "a\nb", "b", nothing, "c"
        #expect(samples.durations == [100, 100, 100, 100, 500, 100])
        #expect(samples.sizes == [2, 3, 5, 3, 2, 3])
    }

    @Test func `Rejects malformed headers`() {
        for data in [Data(), Data(count: 200), Data([0, 0, 0, 8]) + Data("moov".utf8)] {
            #expect(throws: MP4SubtitleMuxer.MuxError.self) {
                try MP4SubtitleMuxer.header(byAdding: [], to: data, at: 0)
            }
        }
    }

    @Test(arguments: [true, false])
    func `AVFoundation finds the subtitles and can still read the media`(isHeaderFirst: Bool) async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let original = try await makeVideo(
            at: directory.appending(path: "original.mp4"), isHeaderFirst: isHeaderFirst)
        let boxes = MP4SubtitleMuxer.boxes(in: original, 0..<original.count)
        let moov = try #require(boxes.first { $0.type == "moov" })
        let mdat = try #require(boxes.first { $0.type == "mdat" })
        #expect((moov.range.lowerBound < mdat.range.lowerBound) == isHeaderFirst)
        let header = try MP4SubtitleMuxer.header(
            byAdding: [
                SubtitleTrack(language: "fra", cues: [SubtitleCue(start: 359_999_999, end: 360_000_000, text: "-")]),
                SubtitleTrack(language: "deu", cues: [SubtitleCue(start: 200, end: 600, text: "Hallo")]),
                SubtitleTrack(language: "eng", cues: [SubtitleCue(start: 200, end: 600, text: "Hello")]),
            ], to: original[moov.range], at: moov.range.lowerBound)
        let url = directory.appending(path: "subtitled.mp4")
        try (original[..<moov.range.lowerBound] + header + original[moov.range.upperBound...]).write(to: url)

        let asset = AVURLAsset(url: url)
        let group = try #require(try await asset.loadMediaSelectionGroup(for: .legible))
        // The system can add options of its own, such as translations.
        #expect(Set(group.options.compactMap(\.extendedLanguageTag)).isSuperset(of: ["de", "en"]))
        var languages: Set<String?> = []
        for track in try await asset.loadTracks(withMediaType: .subtitle) {
            languages.insert(try await track.load(.languageCode))
        }
        #expect(languages == ["deu", "eng"])

        let text = try await readSamples(of: .subtitle, in: asset)
        #expect(text.contains(Data([0, 5]) + Data("Hallo".utf8)))
        #expect(text.contains(Data([0, 5]) + Data("Hello".utf8)))

        let video = try await readSamples(of: .video, in: asset)
        #expect(!video.isEmpty)
        let originalAsset = AVURLAsset(url: directory.appending(path: "original.mp4"))
        #expect(try await readSamples(of: .video, in: originalAsset) == video)
    }

    /// Creates a one second video.
    private func makeVideo(at url: URL, isHeaderFirst: Bool) async throws -> Data {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = isHeaderFirst
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
            ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input)
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<10 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(10)) }
            #expect(
                adaptor.append(
                    try #require(buffer), withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 1))
        await writer.finishWriting()
        return try Data(contentsOf: url)
    }

    private func readSamples(of type: AVMediaType, in asset: AVAsset) async throws -> [Data] {
        let reader = try AVAssetReader(asset: asset)
        var outputs: [AVAssetReaderTrackOutput] = []
        for track in try await asset.loadTracks(withMediaType: type) {
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            reader.add(output)
            outputs.append(output)
        }
        try #require(reader.startReading())
        var result: [Data] = []
        for output in outputs {
            while let sample = output.copyNextSampleBuffer() {
                for single in try sample.singleSampleBuffers() {
                    if let data = try single.dataBuffer?.dataBytes() { result.append(data) }
                }
            }
        }
        return result
    }
}
