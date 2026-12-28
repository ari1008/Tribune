// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import CoreGraphics

/// The featured title: edge to edge from the top of the screen, behind the bar, with the first shelf in sight below it.
/// The picture sits behind the collection view and the text in a cell of it, so both read their place here.
enum HeroCardMetrics {
    static let height: CGFloat = 580
    /// From the screen's edge to the text and buttons.
    static let side: CGFloat = MediaRowMetrics.rowLeading
    static let bottomInset: CGFloat = 40
    static let shelfGap: CGFloat = 10
    /// Room under the first shelf when it scrolls into sight.
    private static let shelfMargin: CGFloat = 40

    /// Where the page rests while the first shelf holds focus: at its top when the whole shelf shows there,
    /// else just far enough to show it.
    static func restingOffset(shelfBottom: CGFloat, viewport: CGFloat) -> CGFloat {
        max(0, shelfBottom + shelfMargin - viewport)
    }
}
