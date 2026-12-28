// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The seasons to ask for, all of them checked at first.
struct IOSSeasonRequestSheet: View {
    let title: String
    let seasons: [SeerrTitle.Season]
    let request: ([Int]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<Int>

    init(title: String, seasons: [SeerrTitle.Season], request: @escaping ([Int]) -> Void) {
        self.title = title
        self.seasons = seasons
        self.request = request
        _chosen = State(initialValue: Set(seasons.map(\.seasonNumber)))
    }

    var body: some View {
        NavigationStack {
            List(seasons) { season in
                Toggle(isOn: Binding(get: { chosen.contains(season.seasonNumber) }, set: { on in
                    if on { chosen.insert(season.seasonNumber) } else { chosen.remove(season.seasonNumber) }
                })) {
                    Text(verbatim: season.name ?? String(localized: "Season \(season.seasonNumber)"))
                    if let count = season.episodeCount { Text("\(count) episodes") }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Request") {
                        request(chosen.sorted())
                        dismiss()
                    }
                    .disabled(chosen.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
