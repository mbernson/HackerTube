//
//  MediaLayout.swift
//  HackerTubePackages
//

import Foundation

/// A different order for the video and audio data of an MP4 file, in which the chunks of a track are grouped together.
///
/// Many recordings alternate between video and audio every few hundredths of a second. With HomePods as the output of
/// an Apple TV, the sound of such files stops after a while, although the video continues. It doesn't when there is
/// about half a second of every track at a time.
///
/// The chunks themselves don't change, only their positions. This describes where the data at a position comes from.
struct MediaLayout: Sendable {
    /// A part of the data that has moved as a whole.
    private struct Segment {
        /// The position in the new order.
        let start: Int
        /// The position in the original file.
        let source: Int
        let count: Int
    }

    private enum TrackKind: Int {
        case video
        case audio
        case other
    }

    private struct Chunk {
        let source: Int
        var count: Int
        /// The position of the chunk's offset in the header.
        let entry: Int
    }

    private struct Track {
        let kind: TrackKind
        let isOffset64Bit: Bool
        /// The chunks, and for each of them the interval of time that it belongs to.
        var chunks: [Chunk] = []
        var intervals: [Int] = []
    }

    /// The part of the file whose data is in a different order. The data around it stays where it is.
    let range: Range<Int>

    private let segments: [Segment]
    /// For every segment, the first position in the original file that it or any later segment needs.
    private let lowestSources: [Int]
    /// For every segment, the end of the part of the original file that it or any earlier segment needs.
    private let highestSources: [Int]

    /// How much data may have to be kept in memory to put it in a different order.
    private static let maximumDistance = 32_000_000

    // MARK: Creating

    /// Groups the chunks in the header (`moov` box), and returns the header with their new positions.
    ///
    /// Returns `nil` if the chunks are large enough already, or if the file can't be reordered.
    static func grouping(_ moov: Data, milliseconds: Int = 500) -> (moov: Data, layout: MediaLayout)? {
        var bytes = [UInt8](moov)
        guard var tracks = bytes.withUnsafeBytes({ readTracks(in: $0, milliseconds: milliseconds) }),
            tracks.contains(where: { $0.kind == .video }),
            // If a track has fewer chunks than intervals, it doesn't alternate more often than that.
            tracks.contains(where: { $0.kind == .audio && $0.chunks.count > 2 * (($0.intervals.last ?? 0) + 1) })
        else { return nil }
        tracks.sort { $0.kind.rawValue < $1.kind.rawValue }
        guard let range = closeGaps(in: &tracks),
            let layout = MediaLayout(tracks: tracks, range: range, header: &bytes)
        else { return nil }
        return (Data(bytes), layout)
    }

    private init?(tracks: [Track], range: Range<Int>, header: inout [UInt8]) {
        var segments: [Segment] = []
        segments.reserveCapacity(tracks.reduce(0) { $0 + $1.chunks.count })
        var next = Array(repeating: 0, count: tracks.count)
        var position = range.lowerBound
        let lastInterval = tracks.compactMap(\.intervals.last).max() ?? 0
        for interval in 0...lastInterval {
            for (index, track) in tracks.enumerated() {
                while next[index] < track.chunks.count, track.intervals[next[index]] <= interval {
                    let chunk = track.chunks[next[index]]
                    next[index] += 1
                    Self.write(position, at: chunk.entry, is64Bit: track.isOffset64Bit, in: &header)
                    guard chunk.count > 0 else { continue }
                    if let last = segments.last, last.source + last.count == chunk.source {
                        segments[segments.count - 1] = Segment(
                            start: last.start, source: last.source, count: last.count + chunk.count)
                    } else {
                        segments.append(Segment(start: position, source: chunk.source, count: chunk.count))
                    }
                    position += chunk.count
                }
            }
        }
        guard position == range.upperBound, !segments.isEmpty else { return nil }

        var lowest = segments.map(\.source)
        for index in lowest.indices.dropLast().reversed() {
            lowest[index] = min(lowest[index], lowest[index + 1])
        }
        var highest = segments.map { $0.source + $0.count }
        for index in highest.indices.dropFirst() {
            highest[index] = max(highest[index], highest[index - 1])
        }
        guard zip(lowest, highest).allSatisfy({ $1 - $0 <= Self.maximumDistance }) else { return nil }

        self.range = range
        self.segments = segments
        lowestSources = lowest
        highestSources = highest
    }

    /// Makes data that isn't part of a chunk belong to the chunk before it, so that every byte has a place.
    ///
    /// Returns the range of all chunks, or `nil` if some of them overlap.
    private static func closeGaps(in tracks: inout [Track]) -> Range<Int>? {
        var order: [(source: Int, track: Int, chunk: Int)] = []
        for (trackIndex, track) in tracks.enumerated() {
            for (chunkIndex, chunk) in track.chunks.enumerated() where chunk.count > 0 {
                order.append((chunk.source, trackIndex, chunkIndex))
            }
        }
        order.sort { $0.source < $1.source }
        guard let first = order.first, let last = order.last else { return nil }
        for (current, following) in zip(order, order.dropFirst()) {
            let distance = following.source - current.source
            guard tracks[current.track].chunks[current.chunk].count <= distance else { return nil }
            tracks[current.track].chunks[current.chunk].count = distance
        }
        return first.source..<last.source + tracks[last.track].chunks[last.chunk].count
    }

    // MARK: Using

    /// The part of the original file that has to be loaded to get the data in the range.
    func sourceRange(for range: Range<Int>) -> Range<Int> {
        lowestSources[index(of: range.lowerBound)]..<highestSources[index(of: range.upperBound - 1)]
    }

    private func index(of position: Int) -> Int {
        var low = 0
        var high = segments.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if segments[middle].start <= position { low = middle } else { high = middle }
        }
        return low
    }

    /// Puts data from the original file in the new order, while it is being loaded.
    struct Reader {
        private let layout: MediaLayout
        private let end: Int
        private var position: Int
        private var index: Int
        /// The data that was loaded and may still be needed.
        private var buffer = Data()
        private var bufferStart: Int

        init(layout: MediaLayout, range: Range<Int>) {
            self.layout = layout
            end = range.upperBound
            position = range.lowerBound
            index = layout.index(of: position)
            bufferStart = layout.lowestSources[index]
        }

        var isFinished: Bool { position == end }

        /// Adds the next part of ``MediaLayout/sourceRange(for:)``, and returns the data that is complete now.
        mutating func append(_ data: Data) -> Data {
            buffer.append(data)
            var result = Data()
            while position < end {
                let segment = layout.segments[index]
                let source = segment.source + position - segment.start
                let count = min(segment.start + segment.count, end) - position
                let offset = source - bufferStart
                guard offset + count <= buffer.count else { break }
                result.append(buffer[buffer.startIndex + offset..<buffer.startIndex + offset + count])
                position += count
                if position == segment.start + segment.count { index += 1 }
            }
            if position < end {
                let unused = min(layout.lowestSources[index] - bufferStart, buffer.count)
                if unused > 1_000_000 {
                    buffer = Data(buffer.dropFirst(unused))
                    bufferStart += unused
                }
            } else {
                buffer = Data()
            }
            return result
        }
    }

    // MARK: Reading the header

    private static func readTracks(in data: UnsafeRawBufferPointer, milliseconds: Int) -> [Track]? {
        guard let moov = boxes(in: data, 0..<data.count)?["moov"]?.first, let traks = boxes(in: data, moov)?["trak"]
        else { return nil }
        var tracks: [Track] = []
        for trak in traks {
            guard let track = readTrack(in: data, trak, milliseconds: milliseconds) else { return nil }
            tracks.append(track)
        }
        return tracks
    }

    private static func readTrack(in data: UnsafeRawBufferPointer, _ trak: Range<Int>, milliseconds: Int) -> Track? {
        guard let mdia = boxes(in: data, trak)?["mdia"]?.first, let media = boxes(in: data, mdia),
            let mdhd = media["mdhd"]?.first, let hdlr = media["hdlr"]?.first, let minf = media["minf"]?.first,
            let stbl = boxes(in: data, minf)?["stbl"]?.first, let tables = boxes(in: data, stbl), mdhd.count >= 24, hdlr.count >= 12
        else { return nil }
        let timescale = uint32(data, mdhd.lowerBound + (data[mdhd.lowerBound] == 1 ? 20 : 12))
        let kind: TrackKind =
            switch uint32(data, hdlr.lowerBound + 8) {
            case 0x7669_6465: .video  // vide
            case 0x736f_756e: .audio  // soun
            default: .other
            }

        let is64Bit = tables["co64"] != nil
        guard timescale > 0,
            let offsets = table(tables["co64"] ?? tables["stco"], entrySize: is64Bit ? 8 : 4, in: data),
            let runs = table(tables["stsc"], entrySize: 12, in: data),
            let durations = table(tables["stts"], entrySize: 8, in: data),
            let stsz = tables["stsz"]?.first, stsz.count >= 12
        else { return nil }
        let fixedSize = uint32(data, stsz.lowerBound + 4)
        let sampleCount = uint32(data, stsz.lowerBound + 8)
        guard fixedSize > 0 || sampleCount <= (stsz.count - 12) / 4 else { return nil }

        var track = Track(kind: kind, isOffset64Bit: is64Bit)
        track.chunks.reserveCapacity(offsets.count)
        track.intervals.reserveCapacity(offsets.count)
        var sample = 0
        var time = 0
        var durationIndex = 0
        var durationsLeft = durations.count > 0 ? uint32(data, durations.start) : 0
        var run = 0
        for chunk in 0..<offsets.count {
            // The runs have the number of their first chunk, which starts at one.
            while run + 1 < runs.count, uint32(data, runs.start + (run + 1) * 12) <= chunk + 1 { run += 1 }
            guard run < runs.count else { return nil }
            let samples = uint32(data, runs.start + run * 12 + 4)
            guard samples <= sampleCount - sample else { return nil }

            track.intervals.append(time * 1000 / timescale / milliseconds)
            var size = fixedSize * samples
            if fixedSize == 0 {
                for index in sample..<sample + samples { size += uint32(data, stsz.lowerBound + 12 + index * 4) }
            }
            sample += samples
            var samplesLeft = samples
            while samplesLeft > 0, durationIndex < durations.count {
                let count = min(samplesLeft, durationsLeft)
                time += count * uint32(data, durations.start + durationIndex * 8 + 4)
                samplesLeft -= count
                durationsLeft -= count
                if durationsLeft == 0 {
                    durationIndex += 1
                    if durationIndex < durations.count {
                        durationsLeft = uint32(data, durations.start + durationIndex * 8)
                    }
                }
            }
            let entry = offsets.start + chunk * (is64Bit ? 8 : 4)
            let high = is64Bit ? uint32(data, entry) : 0
            guard high < 0x1000_0000 else { return nil }
            let source = is64Bit ? high << 32 | uint32(data, entry + 4) : uint32(data, entry)
            track.chunks.append(Chunk(source: source, count: size, entry: entry))
        }
        return track
    }

    /// The entries of a box that has a version, flags and a number of entries.
    private static func table(
        _ boxes: [Range<Int>]?, entrySize: Int, in data: UnsafeRawBufferPointer
    ) -> (start: Int, count: Int)? {
        guard let box = boxes?.first, box.count >= 8 else { return nil }
        let count = uint32(data, box.lowerBound + 4)
        guard count <= (box.count - 8) / entrySize else { return nil }
        return (box.lowerBound + 8, count)
    }

    /// The contents of the boxes in the range, by type. Returns `nil` if one of them is malformed.
    private static func boxes(in data: UnsafeRawBufferPointer, _ range: Range<Int>) -> [String: [Range<Int>]]? {
        var result: [String: [Range<Int>]] = [:]
        var offset = range.lowerBound
        while offset + 8 <= range.upperBound {
            let size = uint32(data, offset)
            // Boxes in the header don't need 64-bit sizes.
            guard size >= 8, size <= range.upperBound - offset else { return nil }
            let type = String(decoding: data[offset + 4..<offset + 8], as: UTF8.self)
            result[type, default: []].append(offset + 8..<offset + size)
            offset += size
        }
        return result
    }

    private static func uint32(_ data: UnsafeRawBufferPointer, _ offset: Int) -> Int {
        Int(UInt32(bigEndian: data.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
    }

    private static func write(_ value: Int, at entry: Int, is64Bit: Bool, in bytes: inout [UInt8]) {
        let count = is64Bit ? 8 : 4
        for index in 0..<count {
            bytes[entry + index] = UInt8(truncatingIfNeeded: value >> (8 * (count - 1 - index)))
        }
    }
}
