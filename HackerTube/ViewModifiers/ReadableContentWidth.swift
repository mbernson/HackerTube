//
//  ReadableContentWidth.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 21/12/2026.
//

import SwiftUI

struct ReadableContentWidth: ViewModifier {
    @ScaledMetric private var maxWidth: CGFloat

    init(maxWidth: CGFloat) {
        _maxWidth = ScaledMetric(wrappedValue: maxWidth, relativeTo: .body)
    }

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: maxWidth, alignment: .leading)
            .padding()
            .frame(maxWidth: .infinity)
    }
}

extension View {
    func readableContentWidth(_ maxWidth: CGFloat = 640) -> some View {
        modifier(ReadableContentWidth(maxWidth: maxWidth))
    }
}
