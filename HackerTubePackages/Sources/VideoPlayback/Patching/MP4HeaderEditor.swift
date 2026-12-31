//
//  MP4HeaderEditor.swift
//  HackerTubePackages
//
//  Created by Mathijs Bernson on 28/12/2026.
//

import Foundation

/// Changes the header (`moov` box) of an MP4 file, without touching its video and audio data.
///
/// In HackerTube, this is necessary for:
/// 1. **Adding subtitle tracks.**
///   AVFoundation has no API for attaching an external subtitle file, and `AVMutableComposition` drops the media
///   selection groups that the system's audio and subtitle menus are built from. A subtitle track inside the file does
///   get the native menu, so this creates one in the same format (`tx3g`) that common tools use.
/// 2. **Repairing files.**
///   Some files play multiple languages at once.
enum MP4HeaderEditor {
    enum EditError: Error {
        /// Header cannot be edited because it is malformed.
        case malformedHeader
        /// None of the tracks has a cue within the duration of the video.
        case noCues
    }

    /// Returns the replacement for the `moov` box: the extended `moov`, followed by an `mdat` box with the subtitles.
    ///
    /// Everything that comes after the `moov` box has to be moved by the difference in size.
    static func header(byAdding tracks: [SubtitleTrack], to moov: Data, at moovOffset: Int) throws -> Data {
        let moov = Data(moov)  // Rebase the indices to zero.
        guard let root = boxes(in: moov, 0..<moov.count).first, root.type == "moov", root.range.count == moov.count,
            let mvhd = boxes(in: moov, root.content).first(where: { $0.type == "mvhd" }),
            mvhd.content.count >= 100
        else { throw EditError.malformedHeader }

        let isVersion1 = moov[mvhd.content.lowerBound] == 1
        guard !isVersion1 || mvhd.content.count >= 112 else { throw EditError.malformedHeader }
        let fields = mvhd.content.lowerBound
        let timescale = moov.uint32(at: fields + (isVersion1 ? 20 : 12))
        let duration = isVersion1 ? try moov.uint64(at: fields + 24) : moov.uint32(at: fields + 16)
        let nextTrackID = moov.uint32(at: mvhd.range.upperBound - 4)
        guard timescale > 0, duration <= UInt32.max, nextTrackID < 0xffff else { throw EditError.malformedHeader }
        let milliseconds = duration * 1000 / timescale
        guard milliseconds <= UInt32.max else { throw EditError.malformedHeader }

        // Placeholder files have a message at 99:59:59 instead of subtitles.
        let tracks = tracks.filter { $0.cues.contains { $0.start < milliseconds } }
        guard !tracks.isEmpty else { throw EditError.noCues }

        let samples = tracks.map { Samples(cues: $0.cues, duration: milliseconds) }

        func makeTracks(dataOffset: Int) -> Data {
            var result = Data()
            var offset = dataOffset
            for (index, (track, samples)) in zip(tracks, samples).enumerated() {
                result.append(
                    makeTrack(
                        id: nextTrackID + index, language: track.language, samples: samples, movieDuration: duration,
                        duration: milliseconds, dataOffset: offset))
                offset += samples.data.count
            }
            return result
        }

        // The size of the tracks doesn't depend on the offset.
        let moovSize = moov.count + makeTracks(dataOffset: 0).count
        let mdat = box("mdat", samples.reduce(into: Data()) { $0.append($1.data) })
        let shift = moovSize - moov.count + mdat.count

        var result = moov
        result.setUInt32(moovSize, at: 0)
        result.setUInt32(nextTrackID + tracks.count, at: mvhd.range.upperBound - 4)
        try shiftChunkOffsets(in: &result, root.content, by: shift, from: moovOffset + moov.count)
        result.append(makeTracks(dataOffset: moovOffset + moovSize + 8))
        result.append(mdat)
        return result
    }

    // MARK: Repairing

    /// Makes the audio tracks alternatives to each other, if the header says that several of them have to be played.
    ///
    /// In some files, multiple audio tracks are enabled and every track has its own alternate group. AVFoundation then
    /// plays all of those languages at once and doesn't offer them in the audio menu. The video tracks have the same
    /// problem in these files, so they are repaired too. The size of the header doesn't change.
    static func repairingTrackSelection(in moov: Data) -> Data {
        var result = Data(moov)  // Rebase the indices to zero.
        guard let root = boxes(in: result, 0..<result.count).first, root.type == "moov" else { return result }
        let tracks = boxes(in: result, root.content).filter { $0.type == "trak" }
            .compactMap { trackSelection(of: $0, in: result) }
        let audio = tracks.filter { $0.mediaType == "soun" }
        guard audio.count(where: \.isEnabled) > 1 else { return result }

        // The groups only have to differ from each other, and from the group of the subtitles that are added.
        for (tracks, group) in [(audio, 0x736f), (tracks.filter { $0.mediaType == "vide" }, 0)] {
            let enabledIndex = tracks.firstIndex(where: \.isEnabled)
            for (index, track) in tracks.enumerated() {
                result[track.groupPosition] = UInt8(group >> 8)
                result[track.groupPosition + 1] = UInt8(group & 0xff)
                if index != enabledIndex {
                    result[track.flagsPosition] &= ~1
                }
            }
        }
        return result
    }

    private struct TrackSelection {
        let mediaType: String
        let isEnabled: Bool
        /// The position of the byte that has the "enabled" flag.
        let flagsPosition: Int
        /// The position of the 16-bit alternate group.
        let groupPosition: Int
    }

    private static func trackSelection(of track: Box, in data: Data) -> TrackSelection? {
        let children = boxes(in: data, track.content)
        guard let tkhd = children.first(where: { $0.type == "tkhd" })?.content, !tkhd.isEmpty,
            let mdia = children.first(where: { $0.type == "mdia" }),
            let hdlr = boxes(in: data, mdia.content).first(where: { $0.type == "hdlr" })?.content, hdlr.count >= 12
        else { return nil }
        // The times are 64-bit in version 1.
        let groupPosition = tkhd.lowerBound + (data[tkhd.lowerBound] == 1 ? 46 : 34)
        guard groupPosition + 2 <= tkhd.upperBound else { return nil }
        let flagsPosition = tkhd.lowerBound + 3
        return TrackSelection(
            mediaType: String(decoding: data[hdlr.lowerBound + 8..<hdlr.lowerBound + 12], as: UTF8.self),
            isEnabled: data[flagsPosition] & 1 == 1, flagsPosition: flagsPosition, groupPosition: groupPosition)
    }

    // MARK: Reading

    struct Box {
        let type: String
        let range: Range<Int>
        let content: Range<Int>
    }

    /// The boxes that are completely inside of the range.
    static func boxes(in data: Data, _ range: Range<Int>) -> [Box] {
        var result: [Box] = []
        var offset = range.lowerBound
        while offset + 8 <= range.upperBound {
            guard let header = boxHeader(in: data, at: offset), header.size <= range.upperBound - offset else { break }
            let end = offset + header.size
            result.append(Box(type: header.type, range: offset..<end, content: offset + header.length..<end))
            offset = end
        }
        return result
    }

    /// The type, total size and header length of the box at the offset, which may extend past the end of the data.
    static func boxHeader(in data: Data, at offset: Int) -> (type: String, size: Int, length: Int)? {
        guard offset + 8 <= data.count else { return nil }
        let type = String(decoding: data[offset + 4..<offset + 8], as: UTF8.self)
        var size = data.uint32(at: offset)
        var length = 8
        if size == 1 {
            guard offset + 16 <= data.count, let largeSize = try? data.uint64(at: offset + 8) else { return nil }
            size = largeSize
            length = 16
        }
        return size >= length ? (type, size, length) : nil
    }

    /// Updates the positions of the existing video and audio data, which are relative to the start of the file.
    ///
    /// Only the data from the position `start` onwards has moved.
    private static func shiftChunkOffsets(
        in data: inout Data, _ range: Range<Int>, by shift: Int, from start: Int
    ) throws {
        for box in boxes(in: data, range) {
            switch box.type {
            case "trak", "mdia", "minf", "stbl":
                try shiftChunkOffsets(in: &data, box.content, by: shift, from: start)
            case "stco", "co64":
                let entrySize = box.type == "stco" ? 4 : 8
                guard box.content.count >= 8 else { throw EditError.malformedHeader }
                let count = data.uint32(at: box.content.lowerBound + 4)
                guard count <= (box.content.count - 8) / entrySize else { throw EditError.malformedHeader }
                for index in 0..<count {
                    let position = box.content.lowerBound + 8 + index * entrySize
                    if entrySize == 4 {
                        var offset = data.uint32(at: position)
                        if offset >= start { offset += shift }
                        guard offset <= UInt32.max else { throw EditError.malformedHeader }
                        data.setUInt32(offset, at: position)
                    } else {
                        var offset = try data.uint64(at: position)
                        if offset >= start { offset += shift }
                        data.setUInt32(offset >> 32, at: position)
                        data.setUInt32(offset & 0xffff_ffff, at: position + 4)
                    }
                }
            default:
                break
            }
        }
    }

    // MARK: Writing

    /// Subtitle samples that cover the whole duration without gaps or overlap, as the format requires.
    struct Samples {
        private(set) var data = Data()
        private(set) var sizes: [Int] = []
        private(set) var durations: [Int] = []

        init(cues: [SubtitleCue], duration: Int) {
            let cues = cues.filter { $0.start < duration && $0.end > $0.start }.sorted { $0.start < $1.start }
            let times = Set(cues.flatMap { [$0.start, min($0.end, duration)] } + [0, duration]).sorted()
            var active: [SubtitleCue] = []
            var next = 0
            for (start, end) in zip(times, times.dropFirst()) {
                active.removeAll { $0.end <= start }
                while next < cues.count, cues[next].start <= start {
                    active.append(cues[next])
                    next += 1
                }
                // Cues that overlap, for example when people talk at the same time, are shown together.
                append(active.map(\.text).joined(separator: "\n"), duration: end - start)
            }
        }

        private mutating func append(_ text: String, duration: Int) {
            let utf8 = Data(text.utf8)
            // The length has to fit in 16 bits. No real cue comes close to that.
            let content = utf8.count <= UInt16.max ? utf8 : Data()
            data.appendUInt16(content.count)
            data.append(content)
            sizes.append(content.count + 2)
            durations.append(duration)
        }
    }

    private static func makeTrack(
        id: Int, language: String, samples: Samples, movieDuration: Int, duration: Int, dataOffset: Int
    ) -> Data {
        var tkhd = uint32s(2, 0, 0, id, 0, movieDuration, 0, 0)  // Flags 2: in the movie, but not enabled by default.
        // Layer, alternate group, volume, reserved. Sharing an alternate group makes the tracks mutually exclusive.
        // The number only has to differ from the group of the audio tracks.
        for value in [0, 0x7375, 0, 0] { tkhd.appendUInt16(value) }
        tkhd.append(uint32s(0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x4000_0000))  // Identity matrix
        tkhd.append(uint32s(1920 << 16, 1080 << 16))

        var mdhd = uint32s(0, 0, 0, 1000, duration)
        mdhd.appendUInt16(packedLanguage(language))
        mdhd.appendUInt16(0)

        var fontTable = Data()
        fontTable.appendUInt16(1)
        fontTable.appendUInt16(1)
        let fontName = Data("Sans-Serif".utf8)
        fontTable.append(UInt8(fontName.count))
        fontTable.append(fontName)

        var sampleEntry = Data(count: 6)
        sampleEntry.appendUInt16(1)  // Data reference index
        sampleEntry.append(uint32s(0))  // Display flags
        sampleEntry.append(contentsOf: [1, 0xff])  // Centered, at the bottom
        sampleEntry.append(Data(count: 12))  // Transparent background, default text box
        sampleEntry.append(contentsOf: [0, 0, 0, 0, 0, 1, 0, 18, 255, 255, 255, 255])  // White text
        sampleEntry.append(box("ftab", fontTable))

        let sampleTable = box(
            "stbl",
            box("stsd", uint32s(0, 1), box("tx3g", sampleEntry)),
            box(
                "stts", uint32s(0, samples.durations.count),
                samples.durations.reduce(into: Data()) { $0.append(uint32s(1, $1)) }),
            box("stsc", uint32s(0, 1, 1, samples.sizes.count, 1)),
            box(
                "stsz", uint32s(0, 0, samples.sizes.count),
                samples.sizes.reduce(into: Data()) { $0.appendUInt32($1) }),
            box("co64", uint32s(0, 1, dataOffset >> 32, dataOffset & 0xffff_ffff))
        )
        return box(
            "trak",
            box("tkhd", tkhd),
            box(
                "mdia",
                box("mdhd", mdhd),
                box("hdlr", uint32s(0, 0), Data("sbtl".utf8), uint32s(0, 0, 0), Data([0])),
                box(
                    "minf",
                    box("nmhd", uint32s(0)),
                    box("dinf", box("dref", uint32s(0, 1), box("url ", uint32s(1)))),
                    sampleTable
                )
            )
        )
    }

    /// Three letters of five bits each.
    private static func packedLanguage(_ language: String) -> Int {
        let isValid = language.utf8.count == 3 && language.utf8.allSatisfy { (0x61...0x7a).contains($0) }
        return (isValid ? language : "und").utf8.reduce(0) { $0 << 5 | Int($1 - 0x60) }
    }

    private static func box(_ type: String, _ contents: Data...) -> Data {
        var data = uint32s(contents.reduce(8) { $0 + $1.count })
        data.append(Data(type.utf8))
        contents.forEach { data.append($0) }
        return data
    }

    private static func uint32s(_ values: Int...) -> Data {
        values.reduce(into: Data()) { $0.appendUInt32($1) }
    }
}

/// Assuming big-endian integers. The offsets are relative to the start of the data, whose indices must start at zero.
private extension Data {
    func uint32(at offset: Int) -> Int {
        self[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
    }

    func uint64(at offset: Int) throws -> Int {
        let high = uint32(at: offset)
        // Also leaves room for adding to the value without overflowing.
        guard high < 0x1000_0000 else { throw MP4HeaderEditor.EditError.malformedHeader }
        return high << 32 | uint32(at: offset + 4)
    }

    mutating func setUInt32(_ value: Int, at offset: Int) {
        for index in 0..<4 {
            self[offset + index] = UInt8(truncatingIfNeeded: value >> (24 - 8 * index))
        }
    }

    mutating func appendUInt16(_ value: Int) {
        append(UInt8(truncatingIfNeeded: value >> 8))
        append(UInt8(truncatingIfNeeded: value))
    }

    mutating func appendUInt32(_ value: Int) {
        appendUInt16(value >> 16)
        appendUInt16(value)
    }
}
