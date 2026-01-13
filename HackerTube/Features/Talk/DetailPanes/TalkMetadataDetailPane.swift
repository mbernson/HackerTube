//
//  TalkMetadataDetailPane.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 24/07/2026.
//

import SwiftUI
import MediaCCCApi

struct TalkMetadataDetailPane: View {
    let talk: Talk
    var viewModel: TalkViewModel
    @Environment(PlaybackController.self) private var playback
    @Environment(AppCoordinator.self) private var coordinator

    /// Selects a recording and, when this talk is loaded in the shared player, switches playback to it.
    private var selectedRecording: Binding<Recording?> {
        Binding {
            viewModel.selectedRecording
        } set: { recording in
            viewModel.selectedRecording = recording
            if let recording, playback.currentTalk?.id == talk.id {
                coordinator.play(talk: talk, recording: recording)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            DurationLabel(duration: talk.duration)

            // Release date
            if let releaseDate = talk.releaseDate {
                ReleaseDateLabel(releaseDate)
            }

            // View count
            ViewCountLabel(numberOfViews: talk.viewCount)

            // Presenters
            if !talk.persons.isEmpty {
                PresentersLabel(presenterNames: talk.persons)
            }

            // Recording
            RecordingSelectionView(recordings: viewModel.recordings, selectedRecording: selectedRecording)

            // Copyright
            CopyrightView(talk: talk, viewModel: viewModel)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CopyrightView: View {
    let talk: Talk
    var viewModel: TalkViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Copyright")
                .font(.headline)

            switch viewModel.copyright {
            case .loading:
                ProgressView()
            case .copyright(let string):
                Text(string)
            case .unknown:
                let title = talk.conferenceTitle
                Text(
                    "No copyright information encoded in video. Please refer to the website of the organizer of \(title) at: \(talk.conferenceURL)",
                    comment: "A label that is shown when no copyright information is available for a talk."
                )
            }
        }
        .font(.caption)
    }
}

#Preview {
    @Previewable @State var viewModel = TalkViewModel()
    let playback = PlaybackController()
    TalkMetadataDetailPane(talk: .example, viewModel: viewModel)
        .environment(playback)
        .environment(AppCoordinator(playback: playback))
}
