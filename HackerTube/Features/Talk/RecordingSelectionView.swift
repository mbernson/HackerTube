//
//  RecordingSelectionView.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 13/01/2026.
//

import MediaCCCApi
import SwiftUI

struct RecordingSelectionView: View {
    let recordings: [Recording]
    @Binding var selectedRecording: Recording?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recording")
                .font(.headline)

            Picker(selection: $selectedRecording) {
                ForEach(recordings) { recording in
                    Label(recording.description, systemImage: recording.systemImageName)
                        .tag(recording)
                }
            } label: {
                Text("Select recording")
            }
            .pickerStyle(.menu)
        }
    }
}

extension Recording {
    var description: String {
        if let width, let height, width > 0 && height > 0 {
            return "\(language) \(folder) (\(width)x\(height))"
        } else {
            return "\(language) \(folder)"
        }
    }

    var systemImageName: String {
        if mimeType.starts(with: "video") {
            return "film"
        } else if mimeType.starts(with: "audio") {
            return "speaker.wave.3"
        } else {
            return "questionmark"
        }
    }
}
