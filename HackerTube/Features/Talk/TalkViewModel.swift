//
//  TalkViewModel.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 29/12/2023.
//

import AVKit
import MediaCCCApi
import Foundation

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
    }

    /// Looks for copyright information in the recordings, once those are loaded.
    ///
    /// This opens the recordings one by one, which can take many seconds, so only call it when the information is shown.
    func loadCopyright() async {
        guard currentTalk != nil, copyright == .loading else { return }
        for recording in recordings where copyright == .loading {
            if let copyrightString = try? await mediaAnalyzer.copyrightMetadata(for: recording) {
                copyright = .copyright(copyrightString)
            }
            // Keep the loading state, so that it starts over when the information is shown again.
            guard !Task.isCancelled else { return }
        }
        if copyright == .loading {
            copyright = .unknown
        }
    }
}
