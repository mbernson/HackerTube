//
//  SubtitleTests.swift
//  HackerTubeTests
//
//  Created by Mathijs Bernson on 28/12/2026.
//

import AVFoundation
import Foundation
import Testing

@testable import VideoPlayback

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
