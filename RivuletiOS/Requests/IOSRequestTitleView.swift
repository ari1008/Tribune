// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// A title in Seerr: what it is, where it stands, and Request. A show asks which seasons.
struct IOSRequestTitleView: View {
    private let id: SeerrTitle.ID
    private let session = SeerrSession.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The list's entry until the title page answers with its seasons and genres.
    @State private var title: SeerrTitle
    /// What your servers have of it, nil until they said.
    @State private var look: SeerrTitle.Look?
    @State private var isLooking = false
    /// Read again when another server is chosen for requests.
    @AppStorage(RequestTarget.key) private var requestTarget = ""
    @EnvironmentObject private var browse: BrowseStore
    @State private var hasDetail = false
    @State private var ratings: [MediaRating] = []
    @State private var loadFailure: String?
    @State private var requestFailure: String?
    @State private var isRequesting = false
    @State private var choosingSeasons = false

    init(title: SeerrTitle) {
        id = title.id
        _title = State(initialValue: title)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                IOSPlexImage(url: title.backdropURL)
                    .frame(maxWidth: .infinity)
                    .frame(height: sizeClass == .regular ? 400 : 200)
                    .clipShape(.rect(cornerRadius: 16, style: .continuous))
                HStack(alignment: .top, spacing: 20) {
                    IOSPlexImage(url: title.posterURL)
                        .frame(width: 120, height: 180)
                        .clipShape(.rect(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 10) {
                        Text(verbatim: title.title).font(.title.bold())
                        if !title.facts.isEmpty {
                            Text(verbatim: title.facts).font(.subheadline).foregroundStyle(.secondary)
                        }
                        if let label = status.label, let symbol = status.symbol {
                            Label(label, systemImage: symbol)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(status.tint)
                        }
                        watchButton
                        requestButton
                        placeButtons
                        if let unanswered = look?.unanswered(for: hasDetail ? title : nil) {
                            IOSUnansweredServers(text: unanswered, isLooking: isLooking) { Task { await findCopy() } }
                        }
                    }
                }
                if let loadFailure {
                    Label(loadFailure, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.secondary)
                }
                if let overview = title.overview, !overview.isEmpty {
                    Text(verbatim: overview).frame(maxWidth: 760, alignment: .leading)
                }
                if !ratings.isEmpty { IOSRatingsRow(ratings: ratings) }
            }
            .padding(IOSShelfGeometry.leading)
        }
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await load()
            await findCopy()
        }
        .task(id: session.revision) { await load() }
        .task(id: browse.providerOrder + [requestTarget]) { await findCopy() }
        // Left open, the page goes from the request to the server's copy by itself.
        .task(id: status.isExpected) {
            while status.isExpected, (try? await Task.sleep(for: .seconds(60))) != nil {
                await load()
                await findCopy()
            }
        }
        .task { ratings = await RatingsClient.shared.ratings(type: id.type == .movie ? "movie" : "show", tmdbID: "\(id.tmdbID)") }
        .sheet(isPresented: $choosingSeasons) {
            IOSSeasonRequestSheet(title: title.title, seasons: look?.missingSeasons(of: title) ?? []) { request(seasons: $0) }
        }
        .alert("Couldn't Request", isPresented: Binding(get: { requestFailure != nil }, set: { if !$0 { requestFailure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(requestFailure ?? "")
        }
    }

    private var status: SeerrAvailability { look?.status(of: title) ?? title.availability }

    @ViewBuilder private var watchButton: some View {
        ForEach(look?.copies ?? []) { copy in
            NavigationLink(value: copy) {
                Label("Watch on \(MediaProviderRegistry.shared.provider(for: copy.ref.providerID)?.displayName ?? "")",
                      systemImage: "play.fill")
            }
            .buttonStyle(.appProminent)
        }
    }

    /// The page's main action, unless a server already has the title: then it asks for what is missing.
    @ViewBuilder private var requestButton: some View {
        // Only the title page knows the seasons, so the button waits for it.
        if hasDetail, let look, look.canRequest(title) {
            if look.copies.isEmpty {
                requestAction.buttonStyle(.appProminent)
            } else {
                requestAction.buttonStyle(.appRaised)
            }
        }
    }

    private var requestAction: some View {
        Button {
            if id.type == .tv { choosingSeasons = true } else { request() }
        } label: {
            Label(title.availability == .notRequested && look?.seasons.isEmpty != false ? "Request" : "Request More Seasons", systemImage: "plus")
                .opacity(isRequesting ? 0 : 1)
                .overlay { if isRequesting { ProgressView() } }
        }
        .disabled(isRequesting)
    }

    @ViewBuilder private var placeButtons: some View {
        ForEach(look?.places ?? []) {
            IOSRequestPlaceButton(place: $0, message: title.requestMessage).buttonStyle(.appRaised)
        }
    }

    private func load() async {
        guard let client = session.client else { return }
        do {
            title = try await client.title(id)
            hasDetail = true
            loadFailure = nil
        } catch {
            if !isCancellationError(error) { loadFailure = error.localizedDescription }
        }
    }

    private func findCopy() async {
        isLooking = true
        defer { isLooking = false }
        let found = await title.look(on: browse.allProviders)
        if !Task.isCancelled { look = found }
    }

    private func request(seasons: [Int] = []) {
        isRequesting = true
        Task {
            defer { isRequesting = false }
            do { try await session.request(id, seasons: seasons) } catch { requestFailure = error.localizedDescription }
        }
    }
}
