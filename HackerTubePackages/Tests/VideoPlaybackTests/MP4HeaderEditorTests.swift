//
//  MP4HeaderEditorTests.swift
//  HackerTubePackages
//
//  Created by Mathijs Bernson on 29/12/2026.
//

import AVFoundation
import Foundation
import Testing

@testable import VideoPlayback

@Suite struct MP4HeaderEditorTests {
    @Test func `Samples cover the whole duration`() {
        let samples = MP4HeaderEditor.Samples(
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
            #expect(throws: MP4HeaderEditor.EditError.self) {
                try MP4HeaderEditor.header(byAdding: [], to: data, at: 0)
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
        let boxes = MP4HeaderEditor.boxes(in: original, 0..<original.count)
        let moov = try #require(boxes.first { $0.type == "moov" })
        let mdat = try #require(boxes.first { $0.type == "mdat" })
        #expect((moov.range.lowerBound < mdat.range.lowerBound) == isHeaderFirst)
        let header = try MP4HeaderEditor.header(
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

    @Test func `Audio tracks that would play at once become a choice`() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        // AVAssetWriter enables all tracks and doesn't group them, unless it is told to.
        let originalURL = directory.appending(path: "original.mp4")
        var data = try await makeVideo(at: originalURL, isHeaderFirst: true, audioLanguages: ["deu", "eng"])
        let original = AVURLAsset(url: originalURL)
        #expect(try await PatchedAsset.needsRepair(original))
        #expect(try await original.loadMediaSelectionGroup(for: .audible)?.options.count != 2)

        let moov = try #require(MP4HeaderEditor.boxes(in: data, 0..<data.count).first { $0.type == "moov" })
        let header = MP4HeaderEditor.repairingTrackSelection(in: data[moov.range])
        #expect(header.count == moov.range.count)
        #expect(MP4HeaderEditor.repairingTrackSelection(in: header) == header)
        data.replaceSubrange(moov.range, with: header)
        let url = directory.appending(path: "repaired.mp4")
        try data.write(to: url)

        let asset = AVURLAsset(url: url)
        #expect(try await !PatchedAsset.needsRepair(asset))
        let group = try #require(try await asset.loadMediaSelectionGroup(for: .audible))
        #expect(group.options.compactMap(\.extendedLanguageTag) == ["de", "en"])
        for type in [AVMediaType.audio, .video] {
            #expect(try await readSamples(of: type, in: asset) == readSamples(of: type, in: original))
        }
    }

    @Test func `Leaves other headers as they are`() async throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try await makeVideo(at: url, isHeaderFirst: true, audioLanguages: ["deu"])
        #expect(try await !PatchedAsset.needsRepair(AVURLAsset(url: url)))
        let moov = try #require(MP4HeaderEditor.boxes(in: data, 0..<data.count).first { $0.type == "moov" })
        #expect(MP4HeaderEditor.repairingTrackSelection(in: data[moov.range]) == data[moov.range])

        for malformed in [Data(), Data(count: 200), Data([0, 0, 0, 8]) + Data("moov".utf8)] {
            #expect(MP4HeaderEditor.repairingTrackSelection(in: malformed) == malformed)
        }
    }

    /// Creates a one second video, with a silent audio track for each of the languages.
    private func makeVideo(at url: URL, isHeaderFirst: Bool, audioLanguages: [String] = []) async throws -> Data {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = isHeaderFirst
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
            ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input)
        writer.add(input)
        let audioInputs = audioLanguages.map { language in
            let input = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
                ])
            input.languageCode = language
            writer.add(input)
            return input
        }
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for audioInput in audioInputs {
            while !audioInput.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(10)) }
            #expect(audioInput.append(try makeSilence()))
            audioInput.markAsFinished()
        }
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

    /// Creates a second of silence.
    private func makeSilence() throws -> CMSampleBuffer {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        buffer.frameLength = buffer.frameCapacity
        let sample = try CMSampleBuffer(
            dataBuffer: nil, dataReady: false, formatDescription: format.formatDescription, numSamples: 44_100,
            sampleTimings: [
                CMSampleTimingInfo(
                    duration: CMTime(value: 1, timescale: 44_100), presentationTimeStamp: .zero,
                    decodeTimeStamp: .invalid)
            ], sampleSizes: [], makeDataReadyHandler: { _ in noErr })
        try sample.setDataBuffer(fromAudioBufferList: buffer.audioBufferList)
        return sample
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
