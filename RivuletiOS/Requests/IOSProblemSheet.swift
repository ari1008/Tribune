// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// What is wrong with a title, for whoever runs the Seerr server.
struct IOSProblemSheet: View {
    let report: ProblemReport
    let target: ProblemReport.Target
    @Environment(\.dismiss) private var dismiss
    @State private var problem = TitleProblem.picture
    @State private var note = ""
    /// nil is the whole show.
    @State private var season: Int?
    @State private var failure: String?
    @State private var isSent = false

    init(report: ProblemReport, target: ProblemReport.Target, season: Int?) {
        self.report = report
        self.target = target
        _season = State(initialValue: season.flatMap { target.seasons.contains($0) ? $0 : nil })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("What's Wrong?", selection: $problem) {
                        ForEach(TitleProblem.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text(verbatim: about)
                } footer: {
                    if (report.target ?? target).reported.contains(problem) { Text("Already reported, and not fixed yet.") }
                }
                if target.episode == nil, !target.seasons.isEmpty {
                    Picker("Season", selection: $season) {
                        Text("All Seasons").tag(Int?.none)
                        ForEach(target.seasons, id: \.self) { Text("Season \($0)").tag(Int?.some($0)) }
                    }
                }
                Section {
                    TextField(problem.needsNote ? "What's Wrong?" : "Add Details (Optional)", text: $note, axis: .vertical).lineLimit(3...6)
                } footer: {
                    Text("Sent to \(target.seerrName) under your name. It is about the copy on \(target.serverName).")
                }
            }
            .navigationTitle("Report a Problem")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if report.isSending {
                        ProgressView()
                    } else {
                        Button("Send", action: send).disabled(!ProblemReport.canSend(problem, note: note))
                    }
                }
            }
            .disabled(report.isSending)
        }
        .presentationDetents([.medium, .large])
        .alert("Couldn't Send", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
        .alert("Report Sent", isPresented: $isSent) {
            Button("OK") { dismiss() }
        } message: {
            Text("Whoever runs \(target.seerrName) can see it now.")
        }
    }

    private var about: String {
        guard let episode = target.episode else { return target.title }
        return "\(target.title) · " + String(localized: "S\(episode.season), E\(episode.number)")
    }

    private func send() {
        Task {
            do {
                try await report.send(problem, note: note, season: season)
                isSent = true
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
