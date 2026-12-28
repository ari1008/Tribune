// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The channels that keep their programmes, and what the chosen one kept, by day. On an iPad they stay side by side.
struct IOSReplayPage: View {
    @StateObject private var model = ReplayPageModel()
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// On an iPhone, the channel opened over the list.
    @State private var opened: Station?

    private var isWide: Bool { sizeClass == .regular }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppTheme.background)
            .navigationTitle("Replay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .navigationDestination(item: $opened) { station in
                IOSReplayDays(model: model)
                    .background(AppTheme.background)
                    .navigationTitle(station.listName)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            }
            .onChange(of: model.sections, initial: true) { openFirst() }
            .onChange(of: isWide) { openFirst() }
    }

    @ViewBuilder
    private var content: some View {
        if let sections = model.sections {
            if sections.isEmpty {
                ContentUnavailableView {
                    Label("No Replay", systemImage: ReplayMark.symbol)
                } description: {
                    Text("None of your channels keeps its past programs.")
                }
            } else if isWide {
                GeometryReader { proxy in
                    HStack(alignment: .top, spacing: 24) {
                        list(sections).frame(width: min(420, proxy.size.width * 0.38))
                        IOSReplayDays(model: model, heading: model.station).frame(maxWidth: .infinity)
                    }
                }
            } else {
                list(sections)
            }
        } else {
            ProgressView()
        }
    }

    private func list(_ sections: [ChannelSection]) -> some View {
        List {
            ForEach(sections) { section in
                Section {
                    ForEach(section.stations) { station in
                        IOSReplayChannelRow(station: station, isSelected: isWide && station.id == model.station?.id) {
                            model.open(station)
                            if !isWide { opened = station }
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8))
                    }
                } header: {
                    Text(verbatim: section.title ?? "").font(.headline).foregroundStyle(AppTheme.text).textCase(nil)
                }
                .listSectionSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    /// Beside the list there is always a channel.
    private func openFirst() {
        if isWide, model.station == nil, let first = model.sections?.first?.stations.first { model.open(first) }
    }
}

private struct IOSReplayChannelRow: View {
    let station: Station
    let isSelected: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                IOSChannelRing(station: station, progress: nil, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: station.replayText).font(.footnote).foregroundStyle(AppTheme.secondaryText)
                    Text(verbatim: station.name).font(.callout.bold()).foregroundStyle(AppTheme.text).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(isSelected ? AppTheme.raisedSurface : .clear, in: .rect(cornerRadius: 16))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
