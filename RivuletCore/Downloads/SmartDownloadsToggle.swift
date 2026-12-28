// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The Smart Downloads switch of one show, for a menu.
struct SmartDownloadsToggle: View {
    let copy: SmartShow.Copy
    let title: String
    @ObservedObject private var downloads = DownloadCenter.shared

    var body: some View {
        Toggle(isOn: Binding(get: { downloads.isSmart(copy) }, set: { downloads.setSmart($0, copy, title: title) })) {
            Text("Smart Downloads")
            Text("Replaces each watched episode with the next")
        }
    }
}

/// The header of a season in the downloads list, with its show's switch.
struct DownloadedSeasonHeader: View {
    let title: String
    let record: DownloadRecord?
    @ObservedObject private var downloads = DownloadCenter.shared

    var body: some View {
        if let record, let copy = record.showCopy {
            HStack {
                Text(verbatim: title)
                Spacer()
                Menu {
                    SmartDownloadsToggle(copy: copy, title: record.item.seriesTitle ?? record.item.displayTitle)
                } label: {
                    Image(systemName: downloads.isSmart(copy) ? "arrow.triangle.2.circlepath.circle.fill" : "ellipsis.circle")
                        .imageScale(.large)
                }
                .fixedSize()
                .accessibilityLabel("Smart Downloads")
                .accessibilityValue(downloads.isSmart(copy) ? Text("On") : Text("Off"))
            }
        } else {
            Text(verbatim: title)
        }
    }
}

/// The settings' list of the shows with Smart Downloads on, each with its way out.
struct SmartDownloadsSection: View {
    @ObservedObject private var downloads = DownloadCenter.shared

    var body: some View {
        Section {
            ForEach(downloads.visibleSmartShows) { show in
                Toggle(isOn: Binding(get: { true }, set: { if !$0 { downloads.removeSmartShow(show.id) } })) {
                    Text(verbatim: show.title)
                }
            }
        } header: {
            Text("Smart Downloads")
        } footer: {
            Text("Turned on for a show from its Download Show menu. Once you finish a downloaded episode, it is deleted from this device and the next one is downloaded over Wi-Fi. Nothing is deleted on the server.")
        }
    }
}
