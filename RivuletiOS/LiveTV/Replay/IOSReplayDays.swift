// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// What the open channel kept: its days as chips, and the programmes of the one picked, the latest first. A tap plays.
struct IOSReplayDays: View {
    @ObservedObject var model: ReplayPageModel
    /// Named over the days where the page's title is not the channel's.
    var heading: Station?
    @EnvironmentObject private var playback: IOSPlaybackController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let heading {
                Text(verbatim: heading.name)
                    .font(.title2.bold())
                    .foregroundStyle(AppTheme.text)
                    .lineLimit(1)
                    .padding(.horizontal, IOSShelfGeometry.leading)
                    .accessibilityAddTraits(.isHeader)
            }
            content
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.listing {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed:
            ContentUnavailableView {
                Label("Couldn't Load", systemImage: "exclamationmark.triangle")
            } actions: {
                Button("Try Again", action: model.reload).buttonStyle(.appRaised)
            }
        case .ready(let channel, let days):
            if let day = model.shownDay {
                IOSChipBar(values: days.map(\.start), selection: day.start, title: { start in days.first { $0.start == start }?.title() ?? "" }) {
                    model.day = $0
                }
                programs(of: day, on: channel)
            } else {
                ContentUnavailableView {
                    Label("No Guide", systemImage: "calendar")
                } description: {
                    Text("Your source does not say what this channel showed.")
                }
            }
        }
    }

    private func programs(of day: ReplayDay, on channel: UnifiedChannel) -> some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                ForEach(day.programs) { program in
                    IOSReplayProgramRow(program: program, channel: channel) {
                        if let replay = model.replay(of: program) { playback.playReplay(replay) }
                    }
                }
            }
            .padding(.horizontal, IOSShelfGeometry.leading - 8)
            .padding(.bottom, 24)
        }
        // Another day or channel starts from its top.
        .id([channel.id, day.start.description])
    }
}

private struct IOSReplayProgramRow: View {
    let program: UnifiedProgram
    let channel: UnifiedChannel
    let play: () -> Void

    private var isAiring: Bool { program.isCurrentlyAiring }

    var body: some View {
        Button(action: play) {
            HStack(alignment: .top, spacing: 14) {
                Text(program.startTime, format: .dateTime.hour().minute())
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .foregroundStyle(AppTheme.secondaryText)
                    .frame(minWidth: 52, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: program.displayTitle).font(.callout.bold()).foregroundStyle(AppTheme.text).lineLimit(2)
                    if isAiring {
                        Text(verbatim: program.untilText).font(.footnote).foregroundStyle(AppTheme.secondaryText)
                    }
                    if let description = program.description, !description.isEmpty {
                        Text(verbatim: description).font(.footnote).foregroundStyle(AppTheme.secondaryText).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                if isAiring { IOSLivePill(text: String(localized: "Live"), dot: false, style: .red) }
                if EPGImageClassifier.shared.wideArt(for: program) != nil {
                    IOSLiveArtwork(channel: channel, program: program, maxPixelSize: 480)
                        .frame(width: 112, height: 63)
                        .clipShape(.rect(cornerRadius: 9))
                }
                Image(systemName: isAiring ? "backward.end.fill" : "play.fill")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.text)
                    .frame(width: 36, height: 36)
                    .background(AppTheme.raisedSurface, in: .circle)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(isAiring ? "Watch from the Start" : "Watch Again")
    }
}
