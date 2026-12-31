//
//  TalkView.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 29/07/2022.
//

import MediaCCCApi
import SwiftUI

struct TalkView: View {
    let talk: Talk
    /// Whether playback of the preferred recording starts as soon as it is known.
    var autoplay = false
    @State private var viewModel = TalkViewModel()
    @State private var error: Error?
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(PlaybackController.self) private var playback

    var body: some View {
        Group {
            #if os(tvOS) || os(visionOS)
            TalkViewTV(talk: talk, viewModel: viewModel)
            #else
            TalkViewDefault(talk: talk, viewModel: viewModel)
            #endif
        }
        .task(id: talk) {
            guard talk != viewModel.currentTalk else { return }
            do {
                try await viewModel.loadRecordings(for: talk)
                // When returning to the talk that is playing, show the recording that is actually playing.
                showPlayingOptions()

                // The user may have left while the recordings were loading.
                if autoplay, !Task.isCancelled, let options = viewModel.options {
                    coordinator.play(options)
                }
            } catch is CancellationError {
            } catch {
                self.error = error
            }
        }
        .onChange(of: playback.options) {
            // The quality and language can also be changed in the player itself.
            showPlayingOptions()
        }
        #if !os(tvOS)
        .toolbar {
            #if !os(visionOS)
            ToolbarItem {
                if let options = viewModel.options {
                    PlaybackOptionsMenu(options: options, slidesOnly: slidesOnly, onSelect: select)
                }
            }
            #endif
            ToolbarItem {
                ShareLink(item: talk.frontendLink)
            }
        }
        #endif
        .alert("Failed to load data from the media.ccc.de API", error: $error)
        .accessibilityIdentifier("TalkView")
        .accessibilityElement(children: .contain)
    }

    /// Shows what is selected in the player, if it has this talk.
    private func showPlayingOptions() {
        // The view model has no talk while the recordings are still loading.
        if viewModel.currentTalk?.id == talk.id, let options = playback.options, options.talk.id == talk.id {
            viewModel.options = options
        }
    }

    #if !os(tvOS) && !os(visionOS)
    /// This can only be chosen while the talk is in the player, because the API doesn't tell which files have the slides.
    private var slidesOnly: Binding<Bool>? {
        guard playback.currentTalk?.id == talk.id, playback.hasSlidesTrack else { return nil }
        return Bindable(playback).showsSlidesOnly
    }

    private func select(_ choice: PlaybackOptions.Choice) {
        viewModel.select(choice)
        if let options = viewModel.options {
            playback.switchOptions(to: options)
        }
    }
    #endif
}

#if !os(tvOS)
/// Talk View with an inline player, used on iOS and macOS.
private struct TalkViewDefault: View {
    let talk: Talk
    var viewModel: TalkViewModel

    @State var selectedDetailPane: TalkDetailPane = .about

    enum TalkDetailPane: Hashable {
        case about, metadata, documents
    }

    var body: some View {
        VStack {
            TalkVideoPlayerView(
                talk: talk,
                options: viewModel.options,
                aspectRatio: viewModel.videoAspectRatio
            )

            Picker("Mode", selection: $selectedDetailPane) {
                Text("About").tag(TalkDetailPane.about)
                Text("Metadata").tag(TalkDetailPane.metadata)
                if !viewModel.documents.isEmpty {
                    Text("Documents").tag(TalkDetailPane.documents)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 4)

            ScrollView {
                switch selectedDetailPane {
                case .about:
                    TalkAboutDetailPane(talk: talk)
                case .metadata:
                    TalkMetadataDetailPane(talk: talk, viewModel: viewModel)
                case .documents:
                    TalkDocumentsDetailPane(talk: talk, documents: viewModel.documents)
                }
            }
            .safeAreaPadding()
        }
        .onChange(of: viewModel.documents.isEmpty) { _, isEmpty in
            // Another talk may not have documents, and then the pane can't be selected anymore.
            if isEmpty, selectedDetailPane == .documents {
                selectedDetailPane = .about
            }
        }
    }
}
#endif

/// Talk View that is specific to tvOS and visionOS.
private struct TalkViewTV: View {
    let talk: Talk
    var viewModel: TalkViewModel
    @Environment(AppCoordinator.self) private var coordinator
    @FocusState private var isWatchButtonFocused: Bool

    var body: some View {
        ScrollView {
            VStack {
                HStack(alignment: .top) {
                    VStack(alignment: .leading) {
                        Text(talk.title)
                            .font(.title.bold())

                        Text(talk.conferenceTitle)
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    TalkThumbnail(talk: talk)
                        .clipShape(RoundedRectangle(cornerRadius: 24))
                        .frame(maxWidth: 768, alignment: .trailing)
                }

                HStack(alignment: .top) {
                    VStack {
                        Button {
                            if let options = viewModel.options {
                                coordinator.play(options)
                            }
                        } label: {
                            Label("Watch", systemImage: "play.fill")
                                .padding(.horizontal, 64)
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(viewModel.options == nil)
                        .focused($isWatchButtonFocused)

                        if let options = viewModel.options {
                            PlaybackOptionsMenu(options: options, onSelect: viewModel.select)
                                #if os(tvOS)
                                .onMoveCommand { direction in
                                    // The description extends below the Watch button, so moving up would go there instead.
                                    if direction == .up {
                                        isWatchButtonFocused = true
                                    }
                                }
                                #endif
                        }
                    }
                    // Make the buttons equally wide
                    .fixedSize(horizontal: true, vertical: false)

                    VStack(alignment: .leading) {
                        // Description
                        if let description = talk.description {
                            TalkDescriptionView(talk: talk, description: description, shortened: true)
                                .font(.body)
                        } else {
                            Text("No description is available for this talk")
                                .italic()
                                .font(.body)
                        }

                        // Metadata
                        HStack {
                            if let releaseDate = talk.releaseDate {
                                ReleaseDateLabel(releaseDate)
                            }

                            DurationLabel(duration: talk.duration)

                            ViewCountLabel(numberOfViews: talk.viewCount)

                            if !talk.persons.isEmpty {
                                PresentersLabel(presenterNames: talk.persons)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            #if os(visionOS)
            .safeAreaPadding()
            #endif
        }
        .onChange(of: viewModel.options != nil) { _, canWatch in
            // Move focus into the content once the Watch button is enabled. Without this, focus can remain on the
            // tab bar, e.g. when the talk was opened from a deep link, and Menu would then exit the app.
            guard canWatch else { return }
            Task { @MainActor in
                isWatchButtonFocused = true
            }
        }
    }
}

#Preview {
    let playback = PlaybackController()
    NavigationStack {
        TalkView(talk: .example)
    }
    .environment(ApiService())
    .environment(playback)
    .environment(AppCoordinator(playback: playback))
}
