//
//  TalkAboutDetailPane.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 24/07/2026.
//

import SwiftUI
import MediaCCCApi

struct TalkAboutDetailPane: View {
    let talk: Talk

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Title
            Text(talk.title)
                .font(.title.bold())

            // Conference/event title
            Text(talk.conferenceTitle)
                .font(.headline)
                .foregroundStyle(.secondary)

            // Description
            if let description = talk.description {
                TalkDescriptionView(description: description)
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("No description is available for this talk")
                    .italic()
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .readableContentWidth()
    }
}

#Preview {
    ScrollView {
        TalkAboutDetailPane(talk: .example)
            .border(.black)
    }
    .safeAreaPadding(.all)
}
