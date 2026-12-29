//
//  URLRequest+Extensions.swift
//  HackerTubePackages
//
//  Created by Mathijs Bernson on 29/12/2026.
//

import Foundation

extension URLRequest {
    init(url: URL, byteRange: Range<Int>) {
        self.init(url: url)
        setValue("bytes=\(byteRange.lowerBound)-\(byteRange.upperBound - 1)", forHTTPHeaderField: "Range")
    }
}
