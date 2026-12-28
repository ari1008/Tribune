// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class DiscoverOfferTests: XCTestCase {
    func test_discoverIsForAdultsWithPlex() {
        XCTAssertTrue(DiscoverOffer.isOffered(plexSignedIn: true, childAge: nil, isContentLimited: false))
        XCTAssertFalse(DiscoverOffer.isOffered(plexSignedIn: false, childAge: nil, isContentLimited: false))
    }

    func test_nobodyWithLimitsSeesTheWholeCatalog() {
        XCTAssertFalse(DiscoverOffer.isOffered(plexSignedIn: true, childAge: 8, isContentLimited: false))
        XCTAssertFalse(DiscoverOffer.isOffered(plexSignedIn: true, childAge: nil, isContentLimited: true))
    }
}
