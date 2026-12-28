// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

extension IOSPlaybackController {
    /// What plays here, for the "Why Is It Stuttering?" test. Nil with nothing playing, on a Chromecast or in Multiview.
    var stutterSubject: StutterSubject? {
        guard let session else { return nil }
        let player = session.player
        let sample: @MainActor () -> StutterSubject.Sample = { StutterSubject.Sample(player.advancedStats(), isWaiting: player.lacksPicture) }
        if let live = session as? IOSLivePlayback { return .channel(live.channel, sample: sample) }
        guard let request = (session as? IOSPlexPlayback)?.request else { return nil }
        if request.isLocal { return .deviceFile(sample: sample) }
        if let playback = request.providerPlayback { return .title(playback, plan: request.plan, sample: sample) }
        return .plexTitle(on: request.serverURL, metadata: request.item, plan: request.plan,
                          session: request.transcodeSessionID, sample: sample)
    }
}

private extension AetherPlayer {
    /// Waiting for data, or never started: both leave the person before a still or black screen.
    var lacksPicture: Bool {
        switch state {
        case .playing: isBuffering || isStalled
        case .idle, .loading, .failed: true
        case .paused, .ended: false
        }
    }
}

/// The "Why Is It Stuttering?" test: one sentence on where the trouble comes from, one on what to do, then what was looked at.
struct IOSStutterTestView: View {
    @State private var check = StutterCheck { IOSPlaybackController.shared.stutterSubject }
    /// A new value runs the test again.
    @State private var attempt = 0

    var body: some View {
        List {
            switch check.state {
            case .testing:
                HStack(spacing: 14) {
                    ProgressView()
                    Text(verbatim: StutterReport.testing).foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            case .done(let facts, let cause):
                result(StutterReport(facts, cause), isSubscription: facts.playback?.origin == .subscription)
            }
        }
        .navigationTitle(Text(verbatim: StutterReport.title))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) { await check.run() }
    }

    @ViewBuilder
    private func result(_ report: StutterReport, isSubscription: Bool) -> some View {
        Section {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Image(systemName: report.symbol)
                    .font(.title2)
                    .foregroundStyle(report.isTrouble ? .orange : .green)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: report.headline).font(.headline)
                    Text(verbatim: report.advice).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)
            Button("Test Again", systemImage: "arrow.clockwise") { attempt += 1 }
        }
        Section {
            ForEach(report.rows) { row in
                LabeledContent {
                    Text(verbatim: row.value)
                        .monospacedDigit()
                        .foregroundStyle(row.mark == .bad ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                } label: {
                    Text(verbatim: row.label)
                }
            }
        } footer: {
            if isSubscription { Text(verbatim: StutterReport.channelNote) }
        }
    }
}

/// The same over a player.
struct IOSStutterTestSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            IOSStutterTestView()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
        .presentationDetents([.medium, .large])
    }
}
