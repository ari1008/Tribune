// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// On a team's page: whether all its matches are recorded, and what becomes of each.
struct IOSTeamRecordingSection: View {
    let team: SportTeam
    @ObservedObject private var recordings = TeamRecordings.shared
    @ObservedObject private var live = LiveTVDataStore.shared

    private var isRecorded: Bool { recordings.records(team) }
    private var matches: [SportEvent] { recordings.matches.filter { $0.involves(team.id) } }

    var body: some View {
        Section {
            Toggle("Record All Matches", isOn: Binding { isRecorded } set: { isOn in
                if isOn { IOSRecordingReminders.allow() }
                Task { await recordings.set(team, isRecorded: isOn) }
            })
            if isRecorded {
                if matches.isEmpty {
                    if recordings.isRefreshing {
                        Label { Text("Searching…") } icon: { ProgressView() }.foregroundStyle(.secondary)
                    } else {
                        Text("No match in the next seven days.").foregroundStyle(.secondary)
                    }
                }
                ForEach(matches) { row($0) }
            }
        } header: {
            Text("Recording")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text(live.hasRecordingSources
                    ? "Your server records the matches, even when Rivulet is closed. New matches are looked for when you open Rivulet, and from time to time in the background."
                    : "iPhone and iPad don’t let a closed app record: open Rivulet before kick-off and keep it on screen. A notification reminds you. A channel that keeps its programs is different: the match is downloaded once it’s over, even when Rivulet is closed.")
                Text("When a subscription gives one stream at a time, nothing else of it can play while a match records.")
            }
        }
        .task(id: live.isLoadingEPG) { if isRecorded { await recordings.refresh() } }
    }

    private func row(_ event: SportEvent) -> some View {
        let state = recordings.states[event.id]
        return VStack(alignment: .leading, spacing: 4) {
            Text(event.name)
            Text(event.start.formatted(.dateTime.weekday(.wide).day().month().hour().minute())).font(.subheadline).foregroundStyle(.secondary)
            if let state {
                Label(state.text, systemImage: state.systemImage)
                    .font(.subheadline)
                    .foregroundStyle(state.needsAttention ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                HStack(spacing: 12) {
                    ForEach(state.actions, id: \.self) { action in
                        Button(action.title) { Task { await recordings.perform(action, on: event) } }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .accessibilityElement(children: .contain)
    }
}
