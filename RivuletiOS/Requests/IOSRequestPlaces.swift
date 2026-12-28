// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import SwiftUI
import UIKit

/// Where the servers that take no request from the app want to be asked: a button each, which opens the place with the
/// title ready to paste.
struct IOSRequestPlaceButton: View {
    let place: RequestLinks.Place
    /// What to paste there; nil opens the place alone.
    var message: String?
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            if let message { UIPasteboard.general.string = message }
            openURL(place.url)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Label(place.title, systemImage: place.isDiscord ? "bubble.left.and.text.bubble.right" : "arrow.up.right.square")
                if message != nil { Text("The title is copied, ready to paste.").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}

/// The Requests page of someone with no request server: only the places to ask at.
struct IOSRequestPlacesView: View {
    let places: [RequestLinks.Place]

    var body: some View {
        List {
            Section {
                ForEach(places) { IOSRequestPlaceButton(place: $0) }
            } footer: {
                Text("This server's owner takes requests there. Search for the title first: it may already be here.")
            }
            Section {
                NavigationLink("Sign In to a Request Server") { IOSSeerrAccountView() }
            }
        }
        .pageTitle(String(localized: "Requests"), display: .automatic)
    }
}
