// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Request on a title's own page: the film or show that no server has, or not the one chosen for requests, or the seasons a show lacks. When a subscription's
/// name could stand for several titles, it asks which one first.
struct IOSTitleRequestButton: View {
    let request: TitleRequest
    @State private var choosingSeasons = false
    @State private var failure: String?

    var body: some View {
        Group {
            if request.choices.isEmpty {
                Button(action: ask) { label }
            } else {
                Menu {
                    Section("Which One?") {
                        ForEach(request.choices) { title in
                            Button(title.nameAndYear) { choose(title) }
                        }
                    }
                } label: {
                    label
                }
                // Otherwise the list turns upside down when it opens upwards.
                .menuOrder(.fixed)
            }
        }
        .disabled(isBusy)
        .sheet(isPresented: $choosingSeasons) {
            IOSSeasonRequestSheet(title: request.title?.title ?? "", seasons: request.seasons) { send(seasons: $0) }
        }
        .alert("Couldn't Request", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private var isBusy: Bool { request.isRequesting || request.isLooking }

    private var label: some View {
        Label(isMore ? "Request More Seasons" : "Request", systemImage: isMore ? "plus" : "tray.and.arrow.down")
            .opacity(isBusy ? 0 : 1)
            .overlay { if isBusy { ProgressView() } }
            .frame(maxWidth: .infinity)
    }

    private func ask() {
        if request.title?.id.type == .tv { choosingSeasons = true } else { send() }
    }

    /// Asks for the picked title at once, unless a server has it or it was asked for already: the page then says so.
    private func choose(_ title: SeerrTitle) {
        Task {
            await request.choose(title)
            if request.canRequest { ask() }
        }
    }

    private var isMore: Bool { request.isMore || request.status != .notRequested }

    private func send(seasons: [Int] = []) {
        Task {
            do { try await request.request(seasons: seasons) } catch { failure = error.localizedDescription }
        }
    }
}

/// What a title's page says under its buttons about asking for it: where the request stands, and the servers' own links,
/// or the server to hear from first.
struct IOSTitleRequestStatus: View {
    let request: TitleRequest

    var body: some View {
        if let label = request.status.label, let symbol = request.status.symbol {
            Label(label, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(request.status.tint)
        }
        if let unanswered = request.unanswered {
            IOSUnansweredServers(text: unanswered, isLooking: request.isLooking) { Task { await request.lookAgain() } }
        }
        if let message = request.title?.requestMessage {
            ForEach(request.places) { IOSRequestPlaceButton(place: $0, message: message).buttonStyle(.appRaised) }
        }
    }
}

/// In place of Request while a server that may have the title is off.
struct IOSUnansweredServers: View {
    let text: String
    let isLooking: Bool
    let lookAgain: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(text, systemImage: "exclamationmark.triangle").font(.subheadline.weight(.semibold))
            Text("It may have what's missing here. You can make a request once it answers.")
                .font(.footnote)
                .foregroundStyle(AppTheme.secondaryText)
            Button(action: lookAgain) {
                Label("Try Again", systemImage: "arrow.clockwise")
                    .opacity(isLooking ? 0 : 1)
                    .overlay { if isLooking { ProgressView() } }
            }
            .buttonStyle(.appRaised)
            .disabled(isLooking)
        }
    }
}
