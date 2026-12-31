//
//  TalkDescriptionView.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 24/07/2026.
//

import SwiftUI
import MediaCCCApi

struct TalkDescriptionView: View {
    let description: String

    var body: some View {
        #if os(tvOS)
        ExpandableDescription(text: description)
        #else
        Text(description)
            .multilineTextAlignment(.leading)
        #endif
    }
}

#Preview {
    TalkDescriptionView(description: Conference.example.description!)
}
