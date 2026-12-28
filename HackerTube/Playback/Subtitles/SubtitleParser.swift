//
//  SubtitleParser.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 28/12/2026.
//

import Foundation

/// Reads the cues from a WebVTT or SubRip (srt) file. Styling, positioning and markup are dropped.
nonisolated enum SubtitleParser {
    static func parse(_ string: String) -> [SubtitleCue] {
        let lines = string
            .replacingOccurrences(of: "\u{feff}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        let isWebVTT = lines.first?.hasPrefix("WEBVTT") == true

        var cues: [SubtitleCue] = []
        var timing: (start: Int, end: Int)?
        var text: [String] = []

        func finishCue() {
            if let timing, !text.isEmpty {
                cues.append(
                    SubtitleCue(start: timing.start, end: timing.end, text: plainText(text.joined(separator: "\n"))))
            }
            timing = nil
            text = []
        }

        for line in lines {
            if line.contains("-->") {
                // The number of this SubRip cue ends up in the text of the previous one if that had no text of its own.
                if !isWebVTT, let last = text.last, Int(last.trimmingCharacters(in: .whitespaces)) != nil {
                    text.removeLast()
                }
                finishCue()
                timing = parseTiming(line)
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                // Some SubRip files have an empty line between the timing and the text.
                if isWebVTT || !text.isEmpty {
                    finishCue()
                }
            } else if timing != nil {
                text.append(line)
            }
        }
        finishCue()
        return cues
    }

    private static func parseTiming(_ line: String) -> (start: Int, end: Int)? {
        let parts = line.components(separatedBy: "-->")
        guard parts.count == 2,
            let start = milliseconds(parts[0]),
            // Cue settings, such as `align:start`, may follow the end time.
            let end = parts[1].split(whereSeparator: \.isWhitespace).first.flatMap({ milliseconds(String($0)) }),
            end > start
        else { return nil }
        return (start, end)
    }

    /// Parses `mm:ss.ttt` or `hh:mm:ss.ttt`. SubRip has a comma instead of the period.
    private static func milliseconds(_ timestamp: String) -> Int? {
        let parts = timestamp.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
            .split(separator: ":")
        guard (2...3).contains(parts.count) else { return nil }
        var seconds = 0.0
        for part in parts {
            guard let value = Double(part), (0..<100_000).contains(value) else { return nil }
            seconds = seconds * 60 + value
        }
        return Int((seconds * 1000).rounded())
    }

    private static func plainText(_ text: String) -> String {
        // Only remove known tags and timestamps. Talks do contain text such as "<LF>".
        text.replacingOccurrences(
            of: #"</?(?:c|i|b|u|v|lang|ruby|rt|font)(?:[.\s][^>]*)?>|<[\d:.]+>"#, with: "", options: .regularExpression
        )
        .replacingOccurrences(of: "&lt;", with: "<")
        .replacingOccurrences(of: "&gt;", with: ">")
        .replacingOccurrences(of: "&nbsp;", with: "\u{a0}")
        .replacingOccurrences(of: "&amp;", with: "&")
    }
}
