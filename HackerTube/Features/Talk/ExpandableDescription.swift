//
//  ExpandableDescription.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 31/12/2026.
//

#if os(tvOS)
import SwiftUI

/// A shortened text that opens in full when selected, modelled after the description in the info panel of the
/// native video player.
struct ExpandableDescription: View {
    let text: String
    var maxNumberOfLines = 5

    @State private var isPresented = false
    @State private var visibleHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    private var isTruncated: Bool {
        fullHeight > visibleHeight + 1
    }

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Text(text)
                .lineLimit(maxNumberOfLines)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { visibleHeight = $0 }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .top) {
                    // Laid out without a line limit, to find out whether the visible text is truncated.
                    Text(text)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { fullHeight = $0 }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .hidden()
                }
                .mask {
                    if isTruncated {
                        moreLabelCutout
                    } else {
                        Rectangle()
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if isTruncated {
                        moreLabel
                    }
                }
                .multilineTextAlignment(.leading)
        }
        .buttonStyle(ExpandableDescriptionButtonStyle())
        .accessibilityLabel(text)
        .fullScreenCover(isPresented: $isPresented) {
            FullDescriptionView(text: text)
        }
    }

    private var moreLabel: some View {
        Text("MORE", comment: "Shown in capitals at the end of a shortened description, which opens in full when selected.")
            .bold()
    }

    /// Fades out the end of the last line, to make room for the “more” label.
    private var moreLabelCutout: some View {
        VStack(spacing: 0) {
            Rectangle()
            HStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 80)
                moreLabel.hidden()
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Highlights the text while it has focus, without moving it out of line with the content around it.
private struct ExpandableDescriptionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration)
    }

    private struct Label: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .background {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(.primary.opacity(configuration.isPressed ? 0.24 : 0.16))
                        .padding(.horizontal, -16)
                        .padding(.vertical, -12)
                        .opacity(isFocused ? 1 : 0)
                }
                .scaleEffect(configuration.isPressed ? 0.99 : 1)
                .animation(.easeOut(duration: 0.2), value: isFocused)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
}

/// Shows the full text on a card, over the dimmed content behind it.
private struct FullDescriptionView: View {
    let text: String

    @State private var scrollPosition = ScrollPosition(edge: .top)
    @State private var scrollOffset: CGFloat = 0
    @State private var maxScrollOffset: CGFloat = 0

    private let verticalPadding: CGFloat = 44
    private let scrollStep: CGFloat = 300

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
                .modifier(CardBackground())
            scrollingContent
                .modifier(CardBackground())
        }
        .frame(width: 820)
        .frame(maxHeight: 800)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .presentationBackground(.black.opacity(0.5))
    }

    /// A scroll view only scrolls to move between focusable views on tvOS. There is just one here, so scroll in steps
    /// when the remote is used to move up or down.
    private var scrollingContent: some View {
        ScrollView {
            content
        }
        .scrollPosition($scrollPosition)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            max(0, geometry.contentSize.height - geometry.containerSize.height)
        } action: { _, newValue in
            maxScrollOffset = newValue
        }
        .scrollIndicatorsFlash(onAppear: true)
        .mask(edgeFade)
        .focusable()
        .onMoveCommand(perform: scroll)
    }

    private func scroll(_ direction: MoveCommandDirection) {
        switch direction {
        case .up: scrollOffset = max(0, scrollOffset - scrollStep)
        case .down: scrollOffset = min(maxScrollOffset, scrollOffset + scrollStep)
        default: return
        }
        withAnimation(.easeOut(duration: 0.3)) {
            scrollPosition.scrollTo(y: scrollOffset)
        }
    }

    private var content: some View {
        Text(text)
            .font(.body)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.vertical, verticalPadding)
    }

    /// Fades out text that scrolls past the edges. At rest, the first and last line stay clear of it.
    private var edgeFade: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: verticalPadding)
            Rectangle()
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: verticalPadding)
        }
    }
}

private struct CardBackground: ViewModifier {
    private let shape = RoundedRectangle(cornerRadius: 32)

    func body(content: Content) -> some View {
        if #available(tvOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
}

#Preview("Truncated") {
    ExpandableDescription(text: String(repeating: "A long description of a talk. ", count: 60))
}

#Preview("Short") {
    ExpandableDescription(text: "It's over before you know it...")
}

#Preview("Full text") {
    FullDescriptionView(text: String(repeating: "A long description of a talk. ", count: 60))
}
#endif
