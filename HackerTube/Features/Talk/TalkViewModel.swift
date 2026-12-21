//
//  TalkViewModel.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 29/12/2023.
//

import AVKit
import MediaCCCApi
import Foundation
import os.log

enum CopyrightState: Equatable {
    case loading
    case copyright(String)
    case unknown
}

@Observable
class TalkViewModel {
    var currentTalk: Talk?
    var recordings: [Recording] = []
    var preferredRecording: Recording?
    var copyright: CopyrightState = .loading

    private let client: MediaCCCApiClient
    private let mediaAnalyzer: MediaAnalyzer
    @ObservationIgnored
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier!, category: "TalkViewModel")

    init() {
        client = .init(urlSession: .mediaCCCApi)
        mediaAnalyzer = .init()
    }

    func loadRecordings(for talk: Talk) async throws {
        let recordings = try await client.recordings(for: talk)
        currentTalk = talk
        self.recordings = recordings
        let hdRecording = recordings.first(where: { $0.isHighQuality && $0.isVideo })
        let sdRecording = recordings.first(where: { !$0.isHighQuality && $0.isVideo })
        let audioRecording = recordings.first(where: { $0.isAudio })
        preferredRecording = hdRecording ?? sdRecording ?? audioRecording
        logRecordings(for: talk)

        let start = ContinuousClock.now
        await loadCopyright(for: recordings)
        logger.notice("Loading copyright metadata took \(start.duration(to: .now), privacy: .public)")
    }

    private func logRecordings(for talk: Talk) {
        for recording in recordings {
            logger.debug(
                """
                Available recording: \(recording.filename, privacy: .public), \
                mime type: \(recording.mimeType, privacy: .public), high quality: \(recording.isHighQuality)
                """)
        }
        logger.notice(
            """
            Talk \(talk.id, privacy: .public) has \(self.recordings.count) recordings, \
            preferred: \(self.preferredRecording?.filename ?? "none", privacy: .public), \
            mime type: \(self.preferredRecording?.mimeType ?? "none", privacy: .public)
            """)
    }

    private func loadCopyright(for recordings: [Recording]) async {
        for recording in recordings where copyright == .loading {
            if let copyrightString = try? await mediaAnalyzer.copyrightMetadata(for: recording) {
                copyright = .copyright(copyrightString)
            }
        }
        if copyright == .loading {
            copyright = .unknown
        }
    }
}
