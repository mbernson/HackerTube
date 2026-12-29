//
//  TalkDocumentsDetailPane.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 29/12/2026.
//

#if !os(tvOS)
import MediaCCCApi
import QuickLook
import SwiftUI

/// Lists the PDF files that come with a talk.
struct TalkDocumentsDetailPane: View {
    let talk: Talk
    let documents: [Recording]

    /// The document that is being downloaded, to show it afterwards.
    @State private var loadingDocument: Recording?
    @State private var previewURL: URL?
    @State private var error: Error?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(documents) { document in
                Button {
                    loadingDocument = document
                } label: {
                    DocumentRow(document: document, isLoading: document == loadingDocument)
                }
                .buttonStyle(.plain)
            }
            .disabled(loadingDocument != nil)
        }
        .readableContentWidth()
        // This also cancels the download when the pane disappears.
        .task(id: loadingDocument) {
            guard let document = loadingDocument else { return }
            defer { loadingDocument = nil }
            do {
                let url = try await DocumentLoader().load(document, of: talk)
                try Task.checkCancellation()
                previewURL = url
            } catch {
                // URLSession has its own error for cancellation.
                if !Task.isCancelled {
                    self.error = error
                }
            }
        }
        .quickLookPreview($previewURL)
        .alert("Failed to load the document", error: $error)
    }
}

private struct DocumentRow: View {
    let document: Recording
    let isLoading: Bool

    var body: some View {
        HStack {
            Label {
                VStack(alignment: .leading) {
                    if document.isSlides {
                        Text("Slides", comment: "Name of a PDF file with the slides of a talk.")
                    } else {
                        Text(verbatim: document.filename)
                    }

                    if !details.isEmpty {
                        Text(verbatim: details)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: "doc.richtext")
            }

            Spacer()

            if isLoading {
                ProgressView()
            }
        }
        .contentShape(.rect)
    }

    /// The language and size, as far as they are known.
    private var details: String {
        var details: [String] = []
        if let languages = document.localizedLanguages {
            details.append(languages)
        }
        // The API rounds down to whole megabytes, so small files have a size of 0.
        if let size = document.size, size.value > 0 {
            details.append(size.formatted(.byteCount(style: .file)))
        }
        return details.joined(separator: " · ")
    }
}

#Preview {
    TalkDocumentsDetailPane(talk: .example, documents: [.examplePDF])
}
#endif
