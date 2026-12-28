// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// Tells of every touch in the app's windows, and leaves each one to the view it was meant for.
@MainActor
final class IOSTouchObserver {
    var onTouch: () -> Void = {}
    private var recognizers: [TouchRecognizer] = []

    func start() {
        stop()
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        recognizers = windows.map { window in
            let recognizer = TouchRecognizer()
            recognizer.onTouch = { [weak self] in self?.onTouch() }
            window.addGestureRecognizer(recognizer)
            return recognizer
        }
    }

    func stop() {
        for recognizer in recognizers { recognizer.view?.removeGestureRecognizer(recognizer) }
        recognizers = []
    }
}

/// Fails at once, so it never holds or cancels a touch.
private final class TouchRecognizer: UIGestureRecognizer {
    var onTouch: () -> Void = {}

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onTouch()
        state = .failed
    }
}
