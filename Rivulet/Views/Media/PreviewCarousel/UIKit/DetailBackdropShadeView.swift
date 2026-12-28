// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import UIKit

/// Takes the page from its artwork to black as the rows under the title come up.
final class DetailBackdropShadeView: UIView {
    init() {
        super.init(frame: .zero)
        backgroundColor = AppColors.background
        isUserInteractionEnabled = false
        update(progress: 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("DetailBackdropShadeView is not Storyboard-backed") }

    func update(progress: CGFloat) {
        alpha = max(0, min(1, progress))
        isHidden = alpha == 0
    }
}
