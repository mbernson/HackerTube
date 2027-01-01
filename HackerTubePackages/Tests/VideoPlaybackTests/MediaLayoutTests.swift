//
//  MediaLayoutTests.swift
//  HackerTubePackages
//

import Foundation
import Testing

@testable import VideoPlayback

@Suite struct MediaLayoutTests {
    /// A file with a header and media data that alternates between its tracks.
    private struct File {
        var moov = Data()
        var media = Data()
        /// The contents of the chunks of every track.
        var chunks: [[Data]] = []
        /// Where the media data starts in the file.
        static let mediaStart = 1000
    }

    private static let milliseconds = 500

    @Test(arguments: [false, true])
    func `Groups the chunks without changing what the tracks contain`(is64Bit: Bool) throws {
        let file = makeFile(is64Bit: is64Bit)
        let (moov, layout) = try #require(MediaLayout.grouping(file.moov))
        #expect(moov.count == file.moov.count)
        #expect(layout.range == File.mediaStart..<File.mediaStart + file.media.count)

        let media = read(layout.range, layout: layout, file: file)
        #expect(media.count == file.media.count)
        #expect(media != file.media)
        let offsets = chunkOffsets(in: moov, is64Bit: is64Bit)
        #expect(offsets.count == file.chunks.count)
        for (offsets, chunks) in zip(offsets, file.chunks) {
            #expect(offsets.count == chunks.count)
            for (offset, chunk) in zip(offsets, chunks) {
                let start = offset - File.mediaStart
                #expect(media[start..<start + chunk.count] == chunk)
            }
        }
    }

    @Test func `Puts half a second of video before half a second of audio`() throws {
        let file = makeFile()
        let moov = try #require(MediaLayout.grouping(file.moov)).moov
        let offsets = chunkOffsets(in: moov, is64Bit: false)
        // A video chunk is 40 ms and an audio chunk is 20 ms, so the intervals start at chunk 13 and 25.
        #expect(offsets[0][..<13].allSatisfy { $0 < offsets[1][0] })
        #expect(offsets[1][..<25].allSatisfy { $0 < offsets[0][13] })
        #expect(offsets[0][13..<25].allSatisfy { $0 > offsets[1][24] && $0 < offsets[1][25] })
    }

    @Test func `Every range has the same data as the whole`() throws {
        let file = makeFile()
        let layout = try #require(MediaLayout.grouping(file.moov)).layout
        let whole = read(layout.range, layout: layout, file: file)
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            let start = Int.random(in: layout.range, using: &generator)
            let end = Int.random(in: start + 1...layout.range.upperBound, using: &generator)
            let expected = whole[start - File.mediaStart..<end - File.mediaStart]
            #expect(read(start..<end, layout: layout, file: file) == expected, "\(start)..<\(end)")
        }
    }

    @Test func `Leaves files alone that have large chunks`() {
        #expect(MediaLayout.grouping(makeFile(samplesPerChunk: 25).moov) == nil)
    }

    @Test func `Leaves files alone that can't be read`() {
        let moov = makeFile().moov
        #expect(MediaLayout.grouping(Data()) == nil)
        #expect(MediaLayout.grouping(Data(count: 200)) == nil)
        for count in stride(from: 8, to: moov.count, by: 97) {
            var truncated = moov.prefix(count)
            truncated.replaceSubrange(0..<4, with: uint32s(count))
            #expect(MediaLayout.grouping(Data(truncated)) == nil)
        }
    }

    @Test func `Leaves files alone when chunks overlap`() {
        #expect(MediaLayout.grouping(makeFile(overlap: true).moov) == nil)
    }

    // MARK: Helpers

    /// Loads the range in parts of random sizes, like a server would send it.
    private func read(_ range: Range<Int>, layout: MediaLayout, file: File) -> Data {
        var reader = MediaLayout.Reader(layout: layout, range: range)
        var source = layout.sourceRange(for: range)
        var result = Data()
        while !source.isEmpty {
            let end = min(source.lowerBound + Int.random(in: 1...3000), source.upperBound)
            let part = file.media[source.lowerBound - File.mediaStart..<end - File.mediaStart]
            result.append(reader.append(part))
            source = end..<source.upperBound
        }
        #expect(reader.isFinished)
        return result
    }

    /// Creates a file of four seconds, with one video and two audio tracks and a gap after some of the chunks.
    private func makeFile(is64Bit: Bool = false, samplesPerChunk: Int = 1, overlap: Bool = false) -> File {
        var file = File()
        // Type, sample duration in milliseconds
        let tracks = [("vide", 40), ("soun", 20), ("soun", 20)]
        var sizes: [[Int]] = [[], [], []]
        var offsets: [[Int]] = [[], [], []]
        file.chunks = [[], [], []]
        for time in stride(from: 0, to: 4000, by: 20 * samplesPerChunk) {
            for (index, track) in tracks.enumerated() where time % (track.1 * samplesPerChunk) == 0 {
                var chunk = Data()
                for _ in 0..<samplesPerChunk {
                    let size = Int.random(in: 1...(index == 0 ? 900 : 90))
                    sizes[index].append(size)
                    chunk.append(Data((0..<size).map { _ in UInt8.random(in: 0...255) }))
                }
                offsets[index].append(File.mediaStart + file.media.count - (overlap && time == 2000 ? 1 : 0))
                file.chunks[index].append(chunk)
                file.media.append(chunk)
                if time % 300 == 0, time < 3900 { file.media.append(Data([1, 2, 3])) }
            }
        }
        let traks = tracks.indices.map { index in
            box(
                "trak",
                box(
                    "mdia",
                    box("mdhd", uint32s(0, 0, 0, 1000, 4000, 0)),
                    box("hdlr", uint32s(0, 0) + Data(tracks[index].0.utf8) + uint32s(0, 0, 0)),
                    box(
                        "minf",
                        box(
                            "stbl",
                            box("stts", uint32s(0, 1, sizes[index].count, tracks[index].1)),
                            box("stsc", uint32s(0, 1, 1, samplesPerChunk, 1)),
                            box("stsz", uint32s(0, 0, sizes[index].count) + sizes[index].reduce(Data()) { $0 + uint32s($1) }),
                            box(
                                is64Bit ? "co64" : "stco",
                                uint32s(0, offsets[index].count)
                                    + offsets[index].reduce(Data()) { $0 + (is64Bit ? uint32s(0, $1) : uint32s($1)) })
                        )
                    )
                ))
        }
        file.moov = box("moov", traks.reduce(Data(), +))
        return file
    }

    private func chunkOffsets(in moov: Data, is64Bit: Bool) -> [[Int]] {
        func find(_ types: [String], in range: Range<Int>) -> [Range<Int>] {
            guard let type = types.first else { return [range] }
            return MP4HeaderEditor.boxes(in: moov, range).filter { $0.type == type }
                .flatMap { find(Array(types.dropFirst()), in: $0.content) }
        }
        return find(["moov", "trak", "mdia", "minf", "stbl", is64Bit ? "co64" : "stco"], in: 0..<moov.count).map { box in
            stride(from: box.lowerBound + 8, to: box.upperBound, by: is64Bit ? 8 : 4).map { position in
                moov[position..<position + (is64Bit ? 8 : 4)].reduce(0) { $0 << 8 | Int($1) }
            }
        }
    }

    private func box(_ type: String, _ contents: Data...) -> Data {
        contents.reduce(uint32s(contents.reduce(8) { $0 + $1.count }) + Data(type.utf8), +)
    }

    private func uint32s(_ values: Int...) -> Data {
        values.reduce(into: Data()) { data, value in
            withUnsafeBytes(of: UInt32(value).bigEndian) { data.append(contentsOf: $0) }
        }
    }
}
