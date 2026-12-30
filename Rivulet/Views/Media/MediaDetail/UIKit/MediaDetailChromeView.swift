// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//  The detail chrome: logo, genre row, description, quality row, and the action
//  and cast row. Shared by `PreviewCardView` and the home hero's `HeroButtonRowView`.
//  It lays out to whatever width its host gives it; the host owns the vignette and the cascade.

import UIKit
import os.log

private let chromeLog = Logger(
    subsystem: "com.rivulet.app",
    category: "MediaDetailChromeView"
)

final class MediaDetailChromeView: UIView {

    /// Sizes shared with the home hero's buttons. The pill width is a floor; long titles grow past it.
    private static let actionButtonHeight: CGFloat = HeroPillButton.buttonHeight
    private static let playProgressTrackWidth: CGFloat = 50
    private static let playProgressTrackHeight: CGFloat = 8
    private static let descriptionMaxWidth: CGFloat = 860
    private static let titleMaxWidth: CGFloat = 1200
    private static let captionFont = UIFont.systemFont(ofSize: 25, weight: .medium)
    private static let descriptionFont = UIFont.systemFont(ofSize: 27, weight: .regular)
    private static let descriptionLineHeight: CGFloat = 35
    private static let castLineHeight: CGFloat = 32.5

    private static func paragraphStyle(lineHeight: CGFloat) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = lineHeight
        p.maximumLineHeight = lineHeight
        p.lineBreakMode = .byTruncatingTail
        return p
    }

    // MARK: - Public surface

    /// `.expandedDetail` makes the action row interactive.
    enum Mode {
        case carouselStable
        case expandedDetail
    }

    var mode: Mode = .carouselStable {
        didSet {
            guard mode != oldValue else { return }
            applyMode()
        }
    }

    /// Current item this chrome is showing. Setting kicks off the
    /// metadata rebuild + async detail fetch.
    var item: MediaItem? {
        didSet {
            guard item != oldValue else { return }
            guard !isRefreshingWatchState else { return }
            applyItem()
        }
    }

    /// Cascade alpha — forwarded directly to `self.alpha`. The host owns
    /// the timing; this view just exposes a typed knob.
    var chromeAlpha: CGFloat {
        get { alpha }
        set { alpha = newValue }
    }

    /// Action callbacks; never invoked in `.carouselStable`, where the action row is inert.
    var onPlay: (() -> Void)?
    var onPlayVersion: ((String) -> Void)?
    /// Plays a file of another item: another copy of this title, or a show's Play episode.
    var onPlayCopy: ((MediaItem, String) -> Void)?
    var onToggleWatchlist: (() -> Void)?
    var onShowFullDescription: ((MediaItemDetail) -> Void)?

    /// The Play pill (rebuilt per item). Exposed so the host cell can point the
    /// focus engine at Play when the detail expands.
    private(set) var playButton: FocusableActionButton?
    /// Preferred focus target for the action row (Play), or nil before detail loads.
    var playFocusable: UIView? { playButton }

    /// Play pill progress fill, held because on a show or season the episode it tracks
    /// arrives asynchronously. Rebuilt with the pill.
    private var playProgressFillWidth: NSLayoutConstraint?
    /// The Play pill's title and progress track. Held so `setPlayTarget` can
    /// rewrite them: the pill is built once and only its watch-derived bits change.
    private weak var playTitleLabel: UILabel?
    private weak var playProgressTrack: UIView?

    // MARK: - State

    /// Monotonic load token. Bumped on every `applyItem()`; async detail
    /// fetch checks against this on completion and discards stale results.
    /// Prevents wrong metadata from snapping in when item changes quickly.
    private var loadToken: UInt64 = 0

    /// Cached detail, populated by `loadDetail()` when it lands. Used to
    /// repopulate genre + quality rows + cast label with richer fields.
    private var detail: MediaItemDetail?

    /// The episode the Play pill names, shown in place of a show's synopsis.
    private var episodeDescription: (prefix: String, body: String)?
    /// That episode's file, for a show or season's quality badges: the show itself has none.
    private var playTargetSource: MediaSource?

    /// Sizes the logo view to the image's aspect, since `.scaleAspectFit` centres the glyphs
    /// and would push them right of the metadata's leading edge.
    private var logoAspectConstraint: NSLayoutConstraint?

    // MARK: - Subviews

    /// Outer vertical stack — bottom-leading aligned by the host. Contains
    /// the metadata block + the action+cast row.
    private let chromeStack: UIStackView = {
        let s = UIStackView()
        s.translatesAutoresizingMaskIntoConstraints = false
        s.axis = .vertical
        // Not .fill: with the block's 860 cap that conflicts and can snap it to the
        // trailing edge. The action row gets its own full-width constraint.
        s.alignment = .leading
        s.spacing = 18
        return s
    }()

    /// Logo or title, facts, description and quality.
    private let metadataBlock: UIStackView = {
        let s = UIStackView()
        s.translatesAutoresizingMaskIntoConstraints = false
        s.axis = .vertical
        s.alignment = .leading
        s.spacing = 18
        return s
    }()

    /// The logo, or the title in its place until `artwork.logo` loads.
    private let logoSlotView: UIView = {
        let v = UIView()
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    private let titleLogoImageView: UIImageView = {
        let v = UIImageView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.contentMode = .scaleAspectFit
        return v
    }()

    private let titleFallbackLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .systemFont(ofSize: 72, weight: .bold)
        l.textColor = AppColors.text
        l.numberOfLines = 2
        l.lineBreakMode = .byTruncatingTail
        return l
    }()

    /// "2024 · 2 h 10 · Drama  [12]"
    private let genreRow: UIStackView = {
        let s = UIStackView()
        s.translatesAutoresizingMaskIntoConstraints = false
        s.axis = .horizontal
        s.spacing = 12
        s.alignment = .center
        return s
    }()

    /// The overview (Apple shows no tagline), up to 3 lines.
    private let descriptionLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = MediaDetailChromeView.descriptionFont
        l.textColor = AppColors.text
        l.numberOfLines = 3
        l.lineBreakMode = .byTruncatingTail
        return l
    }()

    /// "⭐ 7.8  [4K] [DV] [5.1]  Server".
    private let qualityRow: UIStackView = {
        let s = UIStackView()
        s.translatesAutoresizingMaskIntoConstraints = false
        s.axis = .horizontal
        s.spacing = 12
        s.alignment = .center
        return s
    }()

    /// Action buttons left, cast label right. A plain view, since a stack view flashes
    /// the buttons stretched wide on the first layout pass.
    private let actionAndCastRow: UIView = {
        let v = UIView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.isUserInteractionEnabled = false
        return v
    }()

    /// Left cluster — the white main button, then the named actions.
    private let actionButtonsStack: UIStackView = {
        let s = UIStackView()
        s.translatesAutoresizingMaskIntoConstraints = false
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = HeroPillButton.rowGap
        return s
    }()

    /// "Starring …" in a 410pt box on the trailing margin, left-aligned, its
    /// bottom on the buttons' bottom. The names are brighter than the label.
    private let castLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = MediaDetailChromeView.captionFont
        l.textColor = .white
        l.numberOfLines = 3
        l.textAlignment = .natural
        l.lineBreakMode = .byTruncatingTail
        return l
    }()

    // MARK: - Init

    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MediaDetailChromeView is not Storyboard-backed")
    }

    private func commonInit() {
        backgroundColor = .clear
        isUserInteractionEnabled = false  // host flips this on for .expandedDetail

        logoSlotView.addSubview(titleLogoImageView)
        logoSlotView.addSubview(titleFallbackLabel)

        addSubview(chromeStack)

        metadataBlock.addArrangedSubview(logoSlotView)
        metadataBlock.addArrangedSubview(genreRow)
        metadataBlock.addArrangedSubview(descriptionLabel)
        metadataBlock.addArrangedSubview(qualityRow)
        // Measured: genre to synopsis 35 and synopsis to date 34.5 against 32 and 30 at 18.
        metadataBlock.setCustomSpacing(21, after: genreRow)
        metadataBlock.setCustomSpacing(22.5, after: descriptionLabel)
        chromeStack.addArrangedSubview(metadataBlock)

        // Apple's rhythm: 18 between the text rows, 32 above the buttons.
        chromeStack.setCustomSpacing(32, after: metadataBlock)
        chromeStack.addArrangedSubview(actionAndCastRow)

        // The two children compete only over the gap, so neither stretches past its content.
        actionAndCastRow.addSubview(actionButtonsStack)
        actionAndCastRow.addSubview(castLabel)

        // Hugging is .required so the stack never stretches beyond the sum
        // of its buttons.
        actionButtonsStack.setContentHuggingPriority(.required, for: .horizontal)
        actionButtonsStack.setContentCompressionResistancePriority(.required, for: .horizontal)

        let castWidth = castLabel.widthAnchor.constraint(equalToConstant: 410)
        castWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            // Chrome stack fills self.
            chromeStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            chromeStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            chromeStack.topAnchor.constraint(equalTo: topAnchor),
            chromeStack.bottomAnchor.constraint(equalTo: bottomAnchor),

            // Logo slot: 126pt tall for the image, or as tall as a title of two lines.
            logoSlotView.heightAnchor.constraint(greaterThanOrEqualToConstant: 126),
            logoSlotView.widthAnchor.constraint(lessThanOrEqualTo: metadataBlock.widthAnchor),
            titleFallbackLabel.topAnchor.constraint(greaterThanOrEqualTo: logoSlotView.topAnchor),
            titleLogoImageView.widthAnchor.constraint(lessThanOrEqualToConstant: 420),

            // Logo image: aspectFit, bottom-leading inside the slot.
            // No fixed height — a 500×120 logo renders at 500×120.
            titleLogoImageView.leadingAnchor.constraint(equalTo: logoSlotView.leadingAnchor),
            titleLogoImageView.trailingAnchor.constraint(lessThanOrEqualTo: logoSlotView.trailingAnchor),
            titleLogoImageView.bottomAnchor.constraint(equalTo: logoSlotView.bottomAnchor),
            titleLogoImageView.topAnchor.constraint(greaterThanOrEqualTo: logoSlotView.topAnchor),
            // Fill the slot at 999, so an extra-wide logo shrinks to the 420 pt width cap.
            titleLogoImageView.heightAnchor.constraint(lessThanOrEqualToConstant: 126),
            {
                let c = titleLogoImageView.heightAnchor.constraint(equalToConstant: 126)
                c.priority = .init(999)
                return c
            }(),

            // Fallback label: bottom-leading inside the slot.
            titleFallbackLabel.leadingAnchor.constraint(equalTo: logoSlotView.leadingAnchor),
            titleFallbackLabel.trailingAnchor.constraint(lessThanOrEqualTo: logoSlotView.trailingAnchor),
            titleFallbackLabel.bottomAnchor.constraint(equalTo: logoSlotView.bottomAnchor),

            descriptionLabel.widthAnchor.constraint(lessThanOrEqualToConstant: Self.descriptionMaxWidth),

            metadataBlock.widthAnchor.constraint(lessThanOrEqualToConstant: Self.titleMaxWidth),

            // The action+cast row spans the full chrome width (the stack is
            // .leading now, so this must be explicit) — buttons leading, cast
            // trailing.
            actionAndCastRow.widthAnchor.constraint(equalTo: chromeStack.widthAnchor),

            actionButtonsStack.leadingAnchor.constraint(equalTo: actionAndCastRow.leadingAnchor),
            actionButtonsStack.topAnchor.constraint(equalTo: actionAndCastRow.topAnchor),
            actionButtonsStack.heightAnchor.constraint(equalToConstant: HeroPillButton.buttonHeight),
            // The words stand under the buttons.
            actionButtonsStack.bottomAnchor.constraint(equalTo: actionAndCastRow.bottomAnchor, constant: -FocusableActionButton.captionSpace),

            // Cast box: 410pt on the trailing margin, at the row's bottom. It may grow upward past the row; nothing sits there.
            castLabel.trailingAnchor.constraint(equalTo: actionAndCastRow.trailingAnchor),
            castLabel.bottomAnchor.constraint(equalTo: actionAndCastRow.bottomAnchor),
            castWidth,

            // Min 24pt gap between buttons and cast box: a very long button
            // row narrows the box, the buttons keep their widths.
            castLabel.leadingAnchor.constraint(greaterThanOrEqualTo: actionButtonsStack.trailingAnchor, constant: 24)
        ])

        applyMode()
    }

    // MARK: - Mode

    private func applyMode() {
        switch mode {
        case .carouselStable:
            actionAndCastRow.isUserInteractionEnabled = false
            isUserInteractionEnabled = false
        case .expandedDetail:
            actionAndCastRow.isUserInteractionEnabled = true
            isUserInteractionEnabled = true
            offerRequest()
            offerReport()
        }
    }

    /// Toggles button focusability without changing mode, so Up from the below-fold
    /// cannot escape into the faded chrome.
    func setActionRowFocusable(_ on: Bool) {
        actionAndCastRow.isUserInteractionEnabled = on
    }

    // MARK: - Reset (host calls during cell reuse)

    /// Clears all displayed content and bumps the load token so any
    /// in-flight async work is discarded. Called by `PreviewCardView`'s
    /// `prepareForReuse`.
    func reset() {
        loadToken &+= 1
        item = nil
        detail = nil
        episodeDescription = nil
        playTargetSource = nil
        clearVersionState()
        if let prev = logoAspectConstraint {
            prev.isActive = false
            logoAspectConstraint = nil
        }
        requestButton = nil
        problemButton = nil
        titleLogoImageView.image = nil
        titleFallbackLabel.text = nil
        titleLogoImageView.isHidden = false
        titleFallbackLabel.isHidden = false
        descriptionLabel.text = nil
        genreRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        qualityRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        actionButtonsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        playButton = nil
        castLabel.text = nil
    }

    /// See `logoAspectConstraint`.
    private func installLogoAspectConstraint(for image: UIImage) {
        guard image.size.height > 0 else { return }
        let aspect = image.size.width / image.size.height
        let c = titleLogoImageView.widthAnchor.constraint(
            equalTo: titleLogoImageView.heightAnchor,
            multiplier: aspect
        )
        c.priority = .required
        c.isActive = true
        logoAspectConstraint = c
    }

    // MARK: - Apply / load

    /// Repaints the watched glyph and Play pill from a re-fetched copy of the item (#228).
    /// Not `item = refreshed`: that rebuilds the action row, which often holds focus.
    func refreshWatchState(from refreshed: MediaItem) {
        guard let current = item, current.ref == refreshed.ref else { return }
        // Keep the stored item current so a later toggle/Play reads fresh state.
        isRefreshingWatchState = true
        item = refreshed
        isRefreshingWatchState = false

        heroWatched = refreshed.isWatched
        updateWatchedIcon()
        setPlayTarget(refreshed)
        // Shows/seasons: the pill moves to the next unwatched episode.
        resolvePlayTarget(for: refreshed, token: loadToken)
    }

    /// Set while `refreshWatchState` swaps the re-fetched item in, so the
    /// `item` `didSet` skips the full rebuild.
    private var isRefreshingWatchState = false

    /// Loads still out for the current item (logo, detail, Play target). At zero
    /// the chrome is final, and nothing swaps in after a fade-in.
    private var pendingLoads = 0
    private var readyWaiters: [() -> Void] = []

    var isContentReady: Bool { pendingLoads == 0 }

    /// Runs `body` once the current item's loads finish (at once if they have).
    /// A new item drops the waiters, whose owner holds its own deadline.
    func whenContentReady(_ body: @escaping () -> Void) {
        if isContentReady { body() } else { readyWaiters.append(body) }
    }

    private func finishLoad(_ token: UInt64) {
        guard token == loadToken, pendingLoads > 0 else { return }
        pendingLoads -= 1
        guard pendingLoads == 0 else { return }
        let waiters = readyWaiters
        readyWaiters = []
        waiters.forEach { $0() }
    }

    private func applyItem() {
        loadToken &+= 1
        let token = loadToken
        pendingLoads = 0
        readyWaiters = []
        episodeDescription = nil
        playTargetSource = nil
        clearVersionState()

        titleLogoImageView.image = nil
        titleFallbackLabel.text = nil
        descriptionLabel.text = nil
        descriptionLabel.attributedText = nil
        resolvedGenres = []
        genreRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        qualityRow.arrangedSubviews.forEach { $0.removeFromSuperview() }

        guard let item = item else { return }

        rebuildGenreRow(item: item, detail: nil)
        rebuildQualityRow(item: item, detail: nil)
        rebuildActionButtons(item: item)
        resolvePlayTarget(for: item, token: token, countsTowardReady: true)

        // Clear any aspect constraint from the previous item — a stale
        // ratio would size the new image wrong while it's loading.
        if let prev = logoAspectConstraint {
            prev.isActive = false
            logoAspectConstraint = nil
        }

        // A cached logo renders on frame 0 with no fallback-text flash.
        let cachedLogo = item.artwork.logo.flatMap { ImageCacheManager.shared.cachedImage(for: $0) }
        if let cachedLogo {
            titleLogoImageView.image = cachedLogo
            titleLogoImageView.isHidden = false
            titleFallbackLabel.isHidden = true
            titleFallbackLabel.text = nil
            installLogoAspectConstraint(for: cachedLogo)
        } else {
            titleFallbackLabel.text = item.title
            titleFallbackLabel.isHidden = false
            titleLogoImageView.isHidden = true
            titleLogoImageView.image = nil
            if let logoURL = item.artwork.logo {
                pendingLoads += 1
                Task { [weak self] in
                    let image = await ImageCacheManager.shared.image(for: logoURL)
                    await MainActor.run {
                        guard let self else { return }
                        defer { self.finishLoad(token) }
                        guard self.loadToken == token else { return }
                        guard let image else { return }
                        self.titleLogoImageView.image = image
                        self.titleLogoImageView.isHidden = false
                        self.titleFallbackLabel.isHidden = true
                        self.installLogoAspectConstraint(for: image)
                    }
                }
            } else if let tmdbID = item.tmdbID {
                // TMDB-mapped items carry no logo in artwork — resolve one
                // from the TMDB images API via the shared cache.
                let type: TMDBMediaType = item.kind == .movie ? .movie : .tv
                pendingLoads += 1
                Task { [weak self] in
                    guard let logoURL = await TMDBLogoCache.shared.logoURL(tmdbId: tmdbID, type: type) else {
                        await MainActor.run { self?.finishLoad(token) }
                        return
                    }
                    let image = await ImageCacheManager.shared.image(for: logoURL)
                    await MainActor.run {
                        guard let self else { return }
                        defer { self.finishLoad(token) }
                        guard self.loadToken == token else { return }
                        guard let image else { return }
                        self.titleLogoImageView.image = image
                        self.titleLogoImageView.isHidden = false
                        self.titleFallbackLabel.isHidden = true
                        self.installLogoAspectConstraint(for: image)
                    }
                }
            }
        }

        // Detail fetch — populates richer genre / rating / quality / cast.
        loadDetail(for: item, token: token)
    }

    /// Async fetch of `MediaItemDetail` through the agnostic provider
    /// registry. Tries `MediaProvider` first (Plex), falls back to
    /// `MetadataSource` (TMDB) for catalog-only items.
    private func loadDetail(for item: MediaItem, token: UInt64) {
        pendingLoads += 1
        Task { [weak self] in
            guard let self else { return }
            guard var fetched = await Self.fetchDetail(item.ref) else {
                await MainActor.run { self.finishLoad(token) }
                return
            }
            // The ratings Worker's scores, only when the server lacks the chosen source (Jellyfin and
            // Emby name none of their own). Capped like the info popup's read. Empty for episodes.
            let needsWorker = MediaRating.detailRating(in: fetched.ratings)?.source != MediaRating.detailSource
            async let extraRatings: [MediaRating] = needsWorker
                ? RatingsClient.shared.ratings(for: fetched, within: 1) : []
            // An episode's own detail has no genres — fall back to the parent
            // show's genres (same as the episode detail page).
            var genres = fetched.genres
            if genres.isEmpty, item.kind == .episode, let showRef = item.grandparentRef,
               let showDetail = await Self.fetchDetail(showRef) {
                genres = showDetail.genres
            }
            let extra = await extraRatings
            if !extra.isEmpty { fetched.ratings = MediaRating.ordered(fetched.ratings + extra) }
            await MainActor.run {
                defer { self.finishLoad(token) }
                guard self.loadToken == token else { return }
                self.detail = fetched
                self.resolvedGenres = genres
                self.applyDetail(item: item, detail: fetched)
                // A show's or season's Versions are its Play episode's, loaded with that episode.
                if item.kind != .show, item.kind != .season { self.loadCopies(of: fetched, token: token) }
            }
        }
    }

    private var resolvedGenres: [String] = []

    /// Titles the pill ("Play S1, E3") through the same `EpisodePicker.resolvePlayTarget`
    /// Play uses, so it names the episode that plays.
    private func resolvePlayTarget(for item: MediaItem, token: UInt64, countsTowardReady: Bool = false) {
        guard item.kind == .show || item.kind == .season else { return }
        if countsTowardReady { pendingLoads += 1 }
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if countsTowardReady { self.finishLoad(token) } }
            guard let provider = MediaProviderRegistry.shared.provider(for: item.ref.providerID),
                  let episode = await EpisodePicker.resolvePlayTarget(for: item, provider: provider),
                  self.loadToken == token
            else { return }
            self.setPlayTarget(episode)
            self.playTargetRef = episode.ref
            // A new target drops the last one's files at once: Versions must never list E3 under a pill that says E4.
            if self.playTargetDetail?.item.ref != episode.ref {
                self.playTargetDetail = nil
                self.dropCopies()
                self.refreshVersionsButton()
            }
            // One fetch for all three: the episode's file names the badges, its overview fills a bare list
            // item's, and its files are the show's Versions.
            let episodeDetail = await Self.fetchDetail(episode.ref)
            // A later resolve may have moved the target while this one fetched.
            guard self.loadToken == token, self.playTargetRef == episode.ref else { return }
            // A failed fetch leaves no Versions button rather than another episode's.
            self.playTargetDetail = episodeDetail
            self.refreshVersionsButton()
            if let episodeDetail { self.loadCopies(of: episodeDetail, token: token) }
            // A failed fetch keeps the badges already shown.
            if let source = episodeDetail?.primarySource { self.playTargetSource = source }
            if let shown = self.item { self.rebuildQualityRow(item: shown, detail: self.detail) }
            self.showEpisodeDescription(for: episode, detail: episodeDetail, page: item.kind)
        }
    }

    /// Swaps the synopsis for the named episode's, from its detail when the list item lacks an overview.
    private func showEpisodeDescription(for episode: MediaItem, detail episodeDetail: MediaItemDetail?, page: MediaKind) {
        var overview = episode.overview
        if overview?.isEmpty != false { overview = episodeDetail?.item.overview }
        episodeDescription = EpisodePicker.episodeDescription(for: episode, overview: overview, on: page)
        if let item, let detail { renderDescription(item: item, detail: detail) }
    }

    private static func fetchDetail(_ ref: MediaItemRef) async -> MediaItemDetail? {
        if let provider = await MainActor.run(body: {
            MediaProviderRegistry.shared.provider(for: ref.providerID)
        }) {
            return try? await provider.fullDetail(for: ref)
        }
        if let source = await MainActor.run(body: {
            MetadataSourceRegistry.shared.source(for: ref.providerID)
        }) {
            return try? await source.itemDetail(ref)
        }
        return nil
    }

    /// Re-render the chrome rows + description + cast with newly-loaded
    /// detail fields. Called only when the fetch lands and the load
    /// token still matches.
    private func applyDetail(item: MediaItem, detail: MediaItemDetail) {
        rebuildGenreRow(item: item, detail: detail)
        rebuildQualityRow(item: item, detail: detail)
        renderDescription(item: item, detail: detail)
        let topCast = detail.cast.prefix(3).map { $0.name }
        if !topCast.isEmpty {
            let attr = NSMutableAttributedString(string: String(localized: "Starring "), attributes: [
                .foregroundColor: AppColors.secondaryText])
            attr.append(NSAttributedString(string: topCast.joined(separator: ", ")))
            attr.addAttribute(.paragraphStyle, value: Self.paragraphStyle(lineHeight: Self.castLineHeight),
                              range: NSRange(location: 0, length: attr.length))
            castLabel.attributedText = attr
        } else {
            castLabel.attributedText = nil
        }
        refreshVersionsButton()
        offerRequest()
        offerReport()
    }

    private func renderDescription(item: MediaItem, detail: MediaItemDetail) {
        let color = AppColors.text
        let style = Self.paragraphStyle(lineHeight: Self.descriptionLineHeight)
        func prefixed(_ prefix: String, _ body: String) {
            let attr = NSMutableAttributedString(string: prefix, attributes: [
                .font: UIFont.systemFont(ofSize: 27, weight: .bold), .foregroundColor: color,
                .paragraphStyle: style])
            attr.append(NSAttributedString(string: body, attributes: [
                .font: Self.descriptionFont, .foregroundColor: color, .paragraphStyle: style]))
            descriptionLabel.attributedText = attr
        }
        if let episode = episodeDescription {
            prefixed(episode.prefix + " ", episode.body)
        } else if let s = item.seasonNumber, let e = item.episodeNumber,
                  let overview = detail.item.overview, !overview.isEmpty {
            prefixed(String(localized: "S\(s), E\(e): "), overview)   // episode page
        } else if let overview = detail.item.overview, !overview.isEmpty {
            descriptionLabel.attributedText = NSAttributedString(string: overview, attributes: [
                .font: Self.descriptionFont, .foregroundColor: color, .paragraphStyle: style])
        }
    }

    // MARK: - Versions

    /// The full detail of the episode Play starts. A show has no files of its own, so its
    /// Versions are that episode's. Cleared the moment the target changes.
    private var playTargetDetail: MediaItemDetail?
    private var playTargetRef: MediaItemRef?
    /// Other copies of what Versions plays, from other libraries and servers.
    private var otherCopies: [VersionPicker.Copy] = []
    /// The ref `otherCopies` belong to; set only once a lookup answers completely, so a failed one is asked again.
    private var otherCopiesKey: String?
    private var copiesTask: Task<Void, Never>?
    /// The menu's rows, computed once per change.
    private var versionOptions: [VersionPicker.Option] = []

    private func clearVersionState() {
        playTargetDetail = nil
        playTargetRef = nil
        dropCopies()
    }

    private func dropCopies() {
        copiesTask?.cancel()
        copiesTask = nil
        otherCopies = []
        otherCopiesKey = nil
    }

    /// What Versions plays: the movie or episode itself, or for a show or season the episode Play starts.
    private var versionSubject: (detail: MediaItemDetail, isPlayTarget: Bool)? {
        guard let item else { return nil }
        if item.kind == .show || item.kind == .season { return playTargetDetail.map { ($0, true) } }
        return detail.map { ($0, false) }
    }

    /// Versions button after Info while the files and the other copies add up to two or more;
    /// removed when a change leaves fewer.
    private func refreshVersionsButton() {
        versionOptions = versionSubject.map { VersionPicker.options(for: $0.detail, copies: otherCopies) } ?? []
        // The row names the other servers that have it.
        if let item { rebuildQualityRow(item: item, detail: detail) }
        if versionOptions.isEmpty {
            versionsButton?.removeFromSuperview()
            versionsButton = nil
            return
        }
        guard versionsButton == nil, let info = infoButton,
              let index = actionButtonsStack.arrangedSubviews.firstIndex(of: info) else { return }
        let button = FocusableActionButton.action(String(localized: "Versions"), systemImage: "square.stack")
        button.onPrimaryAction = { [weak self, weak button] in
            guard let self, let button, let host = self.hostViewController,
                  let subject = self.versionSubject, let shown = self.item else { return }
            let target = subject.detail.item
            let title = subject.isPlayTarget
                ? EpisodePicker.playTitle(for: target, on: shown.kind) : String(localized: "Play Version")
            VersionPicker.present(self.versionOptions, title: title, from: host,
                                  sourceFrame: button.convert(button.bounds, to: nil)) { [weak self] option in
                switch VersionPicker.pick(option, playTarget: subject.isPlayTarget ? target : nil, shown: target) {
                case .version(let id): self?.onPlayVersion?(id)
                case .item(let item, let id): self?.onPlayCopy?(item, id)
                }
            }
        }
        actionButtonsStack.insertArrangedSubview(button, at: index + 1)
        versionsButton = button
    }

    /// Versions' other copies of `subject`: the movie or episode itself, or a show's Play episode.
    private func loadCopies(of subject: MediaItemDetail, token: UInt64) {
        let key = Self.copiesKey(subject.item.ref)
        guard otherCopiesKey != key, let shown = item else { return }
        let servers = TitleCopies.servers(for: shown)
        guard !servers.isEmpty else { return }
        copiesTask?.cancel()
        copiesTask = Task { @MainActor [weak self] in
            let found = await TitleCopies.versions(of: subject, on: servers)
            self?.landCopies(found, key: key, token: token)
        }
    }

    private func landCopies(_ found: TitleCopies.Result, key: String, token: UInt64) {
        // The Play target moved on while this was asked.
        guard !Task.isCancelled, loadToken == token,
              let subject = versionSubject, Self.copiesKey(subject.detail.item.ref) == key else { return }
        if found.complete { otherCopiesKey = key }
        otherCopies = found.copies
        refreshVersionsButton()
    }

    private static func copiesKey(_ ref: MediaItemRef) -> String { ref.providerID + "/" + ref.itemID }

    // MARK: - Row builders

    private func rebuildActionButtons(item: MediaItem) {
        actionButtonsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        requestButton = nil
        problemButton = nil

        // Metadata-only items have no provider, so Play and Watched would no-op.
        if item.isMetadataOnly {
            rebuildMetadataOnlyActions(item: item)
            return
        }

        let play = makePlayPill(item: item)
        play.onPrimaryAction = { [weak self] in self?.onPlay?() }
        // Movie/episode: the item's own state. Show/season: reads "Play" until
        // the Play target resolves async in `resolvePlayTarget`.
        setPlayTarget(item)

        let watched = FocusableActionButton.action(String(localized: "Watched"), systemImage: "checkmark")
        watchedButton = watched
        heroWatched = item.isWatched
        updateWatchedIcon()
        watched.onPrimaryAction = { [weak self] in self?.toggleWatched(item) }

        let watchlist = FocusableActionButton.action(String(localized: "My List"), systemImage: "plus")
        watchlistButton = watchlist
        heroOnWatchlist = false
        updateWatchlistIcon()
        let ref = item.ref
        Task { [weak self] in
            guard let p = MediaProviderRegistry.shared.provider(for: ref.providerID) else { return }
            let on = await p.isOnWatchlist(ref)
            await MainActor.run { self?.heroOnWatchlist = on; self?.updateWatchlistIcon() }
        }
        watchlist.onPrimaryAction = { [weak self] in self?.toggleWatchlist(item) }

        // Movies and shows on a server that keeps favorites.
        let favorite: FocusableActionButton? = FavoritesFeed.canFavorite(item) ? FocusableActionButton.action(String(localized: "Favorite"), systemImage: "heart") : nil
        favoriteButton = favorite
        heroFavorite = item.userState.isFavorite
        updateFavoriteIcon()
        favorite?.onPrimaryAction = { [weak self] in self?.toggleFavorite(item) }

        let info = FocusableActionButton.action(String(localized: "Details"), systemImage: "info.circle")
        infoButton = info
        info.onPrimaryAction = { [weak self] in
            guard let self, let detail = self.detail else { return }
            self.onShowFullDescription?(detail)
        }

        actionButtonsStack.addArrangedSubview(play)
        // Jellyfin has no watchlist: its add throws, so the button would flip
        // and snap back. Nil provider keeps today's behaviour.
        if MediaProviderRegistry.shared.provider(for: item.ref.providerID)?.supportsWatchlist ?? true {
            actionButtonsStack.addArrangedSubview(watchlist)
        }
        actionButtonsStack.addArrangedSubview(watched)
        if let favorite { actionButtonsStack.addArrangedSubview(favorite) }
        // A show shuffles every episode.
        if item.kind == .show {
            let shuffle = FocusableActionButton.action(String(localized: "Shuffle"), systemImage: "shuffle")
            shuffle.onPrimaryAction = { [weak self] in
                guard let self, let host = self.hostViewController else { return }
                ShufflePlayback.shuffle(show: item, from: host)
            }
            actionButtonsStack.addArrangedSubview(shuffle)
        }
        actionButtonsStack.addArrangedSubview(info)
        // An episode's Watched acts on the episode alone; the whole show is
        // marked from the show's own page, which this opens.
        if item.kind == .episode, let showRef = item.grandparentRef, !showRef.itemID.isEmpty {
            let goToShow = FocusableActionButton.action(String(localized: "Show"), systemImage: "tv")
            goToShow.onPrimaryAction = { [weak self] in
                guard let self, let host = self.hostViewController else { return }
                PreviewCarouselViewController.openShowDetail(showRef, from: host)
            }
            actionButtonsStack.addArrangedSubview(goToShow)
        }
        playButton = play
    }

    /// Asks for the title when no server has it, or for a show's missing seasons.
    private var requestButton: DetailRequestButton?

    /// Only on an open page: a card passing by asks the servers nothing.
    private func offerRequest() {
        guard mode == .expandedDetail, requestButton == nil, let detail, detail.item.ref == item?.ref else { return }
        var shown: UIView?
        requestButton = DetailRequestButton(detail, host: { [weak self] in self?.hostViewController }, show: { [weak self] button in
            shown?.removeFromSuperview()
            shown = button
            guard let self, let button else { return }
            // Beside the pill, or after a show's own buttons. Nothing already there moves out from under the focus.
            let stack = actionButtonsStack
            stack.insertArrangedSubview(button, at: DetailRequestButton.asksForWhole(detail.item) ? min(1, stack.arrangedSubviews.count) : stack.arrangedSubviews.count)
        })
    }

    /// Tells whoever runs Seerr that something is wrong with the copy they look after.
    private var problemButton: DetailProblemButton?

    private func offerReport() {
        guard mode == .expandedDetail, problemButton == nil, let detail, detail.item.ref == item?.ref else { return }
        problemButton = DetailProblemButton(detail, host: { [weak self] in self?.hostViewController }, show: { [weak self] in
            // Last: nothing moves out from under the focus.
            self?.actionButtonsStack.addArrangedSubview($0)
        })
    }

    private var hostViewController: UIViewController? {
        sequence(first: self as UIResponder, next: \.next).first { $0 is UIViewController } as? UIViewController
    }

    /// Watchlist pill (Plex Discover, by tmdb guid) and Info. No Watched: external items have no watch state.
    private func rebuildMetadataOnlyActions(item: MediaItem) {
        let pill = makeWatchlistPill(item: item)

        let info = FocusableActionButton.action(String(localized: "Details"), systemImage: "info.circle")
        info.onPrimaryAction = { [weak self] in
            guard let self, let detail = self.detail else { return }
            self.onShowFullDescription?(detail)
        }

        actionButtonsStack.addArrangedSubview(pill)
        actionButtonsStack.addArrangedSubview(info)
        // The pill is the row's primary focus target (playFocusable feeds
        // the carousel's land-on-primary routing).
        playButton = pill
    }

    private func makeWatchlistPill(item: MediaItem) -> FocusableActionButton {
        let (pill, _, icon, _) = FocusableActionButton.pill(title: String(localized: "My List"), systemImage: "plus")
        guard let tmdbID = item.tmdbID else { return pill }
        let guid = "tmdb://\(tmdbID)"

        func render() {
            let isOn = PlexWatchlistService.shared.contains(guid: guid)
                || PlexWatchlistService.shared.contains(tmdbId: tmdbID)
            icon.image = UIImage(systemName: isOn ? "checkmark" : "plus")
        }
        render()

        pill.onPrimaryAction = { [weak pill] in
            Task { @MainActor in
                let service = PlexWatchlistService.shared
                if service.contains(guid: guid) || service.contains(tmdbId: tmdbID) {
                    await service.remove(guid: guid)
                } else if let entry = PlexWatchlistItem(tmdb: item) {
                    await service.add(guid: guid, item: entry)
                }
                _ = pill  // keep the pill alive through the await for render
                render()
            }
        }
        return pill
    }

    private weak var watchedButton: FocusableActionButton?
    private weak var watchlistButton: FocusableActionButton?
    private weak var infoButton: FocusableActionButton?
    private weak var versionsButton: FocusableActionButton?
    private var heroWatched = false
    private var heroOnWatchlist = false
    private weak var favoriteButton: FocusableActionButton?
    private var heroFavorite = false

    private func toggleWatched(_ item: MediaItem) {
        // The stored item, not the one captured at build: a refresh since then
        // carries the show's current episode counts.
        let current = self.item ?? item
        if current.kind == .show { confirmShowWatchChange(current); return }
        setWatched(!heroWatched, current)
    }

    /// A show's Watched changes every episode at once, so it asks first and
    /// says how many episodes are already watched.
    private func confirmShowWatchChange(_ show: MediaItem) {
        guard let host = hostViewController else { return }
        let prompt = ShowWatchPrompt(progress: show.childProgress)
        let alert = UIAlertController(title: show.title, message: prompt.message, preferredStyle: .alert)
        for choice in prompt.choices {
            alert.addAction(UIAlertAction(title: choice.title, style: .default) { [weak self] _ in
                self?.setWatched(choice.markWatched, show)
            })
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        host.present(alert, animated: true)
    }

    private func setWatched(_ target: Bool, _ item: MediaItem) {
        heroWatched = target
        updateWatchedIcon()
        Task {
            guard let p = MediaProviderRegistry.shared.provider(for: item.ref.providerID) else { return }
            if target { try? await p.markPlayed(item.ref) } else { try? await p.markUnplayed(item.ref) }
            // Repaint every surface showing watch state, as the player does (#270).
            NotificationCenter.default.post(name: .plexDataNeedsRefresh, object: nil)
        }
    }

    private func toggleWatchlist(_ item: MediaItem) {
        heroOnWatchlist.toggle()
        updateWatchlistIcon()
        let target = heroOnWatchlist
        Task { [weak self] in
            guard let p = MediaProviderRegistry.shared.provider(for: item.ref.providerID) else { return }
            do {
                if target { try await p.addToWatchlist(item.ref) } else { try await p.removeFromWatchlist(item.ref) }
            } catch {
                // The optimistic flip above was a promise the server didn't keep
                // (unmatched item, no Discover match). Put the icon back rather
                // than leave it claiming a state that won't survive reopening.
                await MainActor.run {
                    guard let self else { return }
                    self.heroOnWatchlist = !target
                    self.updateWatchlistIcon()
                }
            }
        }
    }

    private func toggleFavorite(_ item: MediaItem) {
        heroFavorite.toggle()
        updateFavoriteIcon()
        let target = heroFavorite
        Task { [weak self] in
            do {
                try await FavoritesFeed.set(target, for: item)
                NotificationCenter.default.post(name: .plexDataNeedsRefresh, object: nil)
            } catch {
                // The server refused: put the heart back, as the watchlist does.
                await MainActor.run {
                    guard let self else { return }
                    self.heroFavorite = !target
                    self.updateFavoriteIcon()
                }
            }
        }
    }

    private func updateFavoriteIcon() {
        favoriteButton?.setAction(String(localized: "Favorite"), systemImage: heroFavorite ? "heart.fill" : "heart")
        favoriteButton?.accessibilityLabel = heroFavorite
            ? String(localized: "Remove from Favorites") : String(localized: "Add to Favorites")
    }

    private func updateWatchedIcon() {
        watchedButton?.setWatched(heroWatched)
    }
    private func updateWatchlistIcon() {
        watchlistButton?.setOnMyList(heroOnWatchlist)
    }

    /// "2024 · 48 min · Drama · Mystery", then the age rating.
    private func rebuildGenreRow(item: MediaItem, detail: MediaItemDetail?) {
        genreRow.arrangedSubviews.forEach { $0.removeFromSuperview() }

        var facts: [String] = []
        if item.kind == .episode, let raw = item.releaseDate, let formatted = Self.formattedAirDate(raw) {
            facts.append(formatted)
        } else if let year = item.year {
            facts.append(String(year))
        }
        if let runtime = item.runtime, runtime > 0 { facts.append(Self.formatRuntime(runtime)) }
        // resolvedGenres includes the parent show's genres for episodes (an episode's own detail has none).
        facts += resolvedGenres.prefix(2)
        if let edition = detail?.item.editionTitle ?? item.editionTitle, !edition.isEmpty { facts.append(edition) }
        if facts.isEmpty { facts = [Self.kindLabel(item.kind)].filter { !$0.isEmpty } }
        if !facts.isEmpty { genreRow.addArrangedSubview(Self.makeCaptionLabel(facts.joined(separator: " · "))) }

        if let contentRating = detail?.contentRating, !contentRating.isEmpty {
            genreRow.addArrangedSubview(Self.makeBadge(contentRating))
        }
    }

    /// The score, the age, the file's quality and where it comes from.
    private func rebuildQualityRow(item: MediaItem, detail: MediaItemDetail?) {
        qualityRow.arrangedSubviews.forEach { $0.removeFromSuperview() }

        // One score, from the source chosen in Appearance, and the Common Sense age; episodes show neither.
        if item.kind != .episode {
            Self.scoreAndAgeViews(ratings: detail?.ratings ?? [], age: detail?.contentAdvisory?.ageRating)
                .forEach(qualityRow.addArrangedSubview)
        }

        for badge in (detail?.primarySource ?? playTargetSource)?.detailBadges ?? [] {
            qualityRow.addArrangedSubview(Self.makeBadge(badge, filled: MediaSource.filledBadges.contains(badge)))
        }
        // With more than one server signed in, which copy this is matters.
        if let server = Self.serverName(for: item) {
            let summary = SourceSummary(server: server, options: versionOptions, copies: otherCopies)
            let others = summary.flatMap { $0.otherServers.isEmpty ? nil : $0.alternatives }
            qualityRow.addArrangedSubview(Self.makeCaptionLabel([server, others].compactMap(\.self).joined(separator: " · ")))
        }
        // An empty row would leave its gap above the buttons.
        qualityRow.isHidden = qualityRow.arrangedSubviews.isEmpty
    }

    /// The item's server by name, only while more than one server is signed in.
    static func serverName(for item: MediaItem, in registry: MediaProviderRegistry? = nil) -> String? {
        let registry = registry ?? .shared
        guard !registry.secondaryProviders.isEmpty,
              let provider = registry.provider(for: item.ref.providerID) else { return nil }
        return provider.displayName
    }

    /// The score (glyph or source name, then value) and the Common Sense age with its green seal.
    static func scoreAndAgeViews(ratings: [MediaRating], age: String?) -> [UIView] {
        var views: [UIView] = []
        if let rating = MediaRating.detailRating(in: ratings) {
            let label = makeCaptionLabel(rating.badgeText)
            let ratingStack: UIStackView
            let emoji: String? = switch rating.source {
            case .rottenTomatoes: rating.value >= 6 ? "🍅" : "🤢"
            case .rottenTomatoesAudience: "🍿"
            // Jellyfin and Emby's community rating: a star, as their own apps draw it.
            case .unknown: "⭐"
            default: nil
            }
            if let emoji {
                let glyph = UIImageView(image: emojiGlyph(emoji))
                glyph.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    glyph.widthAnchor.constraint(equalToConstant: 20),
                    glyph.heightAnchor.constraint(equalToConstant: 20)
                ])
                ratingStack = UIStackView(arrangedSubviews: [glyph, label])
                ratingStack.spacing = 2
            } else {
                ratingStack = UIStackView(arrangedSubviews: [makeCaptionLabel(rating.name), label])
                ratingStack.spacing = 6
            }
            ratingStack.axis = .horizontal
            ratingStack.alignment = .center
            views.append(ratingStack)
        }
        if let age {
            let seal = UIImageView(image: UIImage(systemName: "checkmark.circle"))
            seal.tintColor = .systemGreen
            seal.contentMode = .scaleAspectFit
            seal.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                seal.widthAnchor.constraint(equalToConstant: 20),
                seal.heightAnchor.constraint(equalToConstant: 20)
            ])
            let ageStack = UIStackView(arrangedSubviews: [seal, makeCaptionLabel(age)])
            ageStack.axis = .horizontal
            ageStack.spacing = 2
            ageStack.alignment = .center
            views.append(ageStack)
        }
        return views
    }

    /// An emoji as the score's glyph (tomato when fresh at 60% and up, nauseated face when rotten,
    /// popcorn for the audience, a star for the server's own score); the system's art, so no
    /// rating-site artwork ships in the app.
    private static func emojiGlyph(_ emoji: String) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { _ in
            let glyph = emoji as NSString
            let font = UIFont.systemFont(ofSize: 17)
            let size = glyph.size(withAttributes: [.font: font])
            glyph.draw(at: CGPoint(x: (20 - size.width) / 2, y: (20 - size.height) / 2), withAttributes: [.font: font])
        }
    }

    // MARK: - Factories

    /// Its text is `setPlayTarget`'s, called right after this returns and again on every refresh.
    private func makePlayPill(item: MediaItem) -> FocusableActionButton {
        let (pill, title, _, content) = FocusableActionButton.pill(title: "", systemImage: "play.fill")
        playTitleLabel = title

        let track = UIView()
        track.backgroundColor = AppColors.progressTrack
        track.layer.cornerRadius = Self.playProgressTrackHeight / 2
        track.clipsToBounds = true
        playProgressTrack = track
        let fill = UIView()
        fill.translatesAutoresizingMaskIntoConstraints = false
        fill.backgroundColor = AppColors.progress
        track.addSubview(fill)
        let fillWidth = fill.widthAnchor.constraint(equalToConstant: 0)
        playProgressFillWidth = fillWidth
        content.insertArrangedSubview(track, at: 1)
        NSLayoutConstraint.activate([
            track.heightAnchor.constraint(equalToConstant: Self.playProgressTrackHeight),
            track.widthAnchor.constraint(equalToConstant: Self.playProgressTrackWidth),
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            fillWidth
        ])
        return pill
    }

    /// Point the Play pill at what pressing it would actually play: `target` is
    /// the hero item for a movie/episode, and the resolved episode for a show.
    /// The bar shows only while the title says Resume, so the two never disagree.
    private func setPlayTarget(_ target: MediaItem) {
        let resumes = target.isInProgress
        playProgressTrack?.isHidden = !resumes
        playProgressFillWidth?.constant = resumes
            ? Self.playProgressTrackWidth * CGFloat(target.watchProgress ?? 0) : 0
        playTitleLabel?.text = EpisodePicker.playTitle(for: target, on: item?.kind ?? target.kind)
    }

    // MARK: - Statics

    private static func formattedAirDate(_ raw: String) -> String? {
        guard let date = plexDateParser.date(from: String(raw.prefix(10))) else { return nil }
        return airDateDisplay.string(from: date)
    }
    private static let plexDateParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let airDateDisplay: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f
    }()

    static func formatRuntime(_ runtime: TimeInterval) -> String {
        let minutes = Int(runtime / 60)
        let hours = minutes / 60
        let remaining = minutes % 60
        if hours > 0 {
            return remaining > 0 ? String(localized: "\(hours)h \(remaining)m") : String(localized: "\(hours)h")
        }
        return String(localized: "\(minutes)m")
    }

    private static func kindLabel(_ kind: MediaKind) -> String {
        switch kind {
        case .movie: return String(localized: "Movie")
        case .show, .season, .episode: return String(localized: "TV Show")
        case .collection: return String(localized: "Collection")
        case .playlist: return String(localized: "Playlist")
        case .person: return String(localized: "Person")
        case .unknown: return ""
        }
    }

    static func makeCaptionLabel(_ text: String) -> UILabel {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.text = text
        l.font = captionFont
        l.textColor = AppColors.secondaryText
        return l
    }

    /// Bordered rating / quality badge.
    static func makeBadge(_ text: String, filled: Bool = false) -> UIView {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = text
        label.font = .systemFont(ofSize: 20, weight: .bold)
        label.textColor = filled ? AppColors.onProminent : AppColors.secondaryText
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.layer.borderWidth = filled ? 0 : 1.5
        container.layer.borderColor = AppColors.progressTrack.cgColor
        container.layer.cornerRadius = 6
        container.backgroundColor = filled ? AppColors.secondaryText : .clear
        container.layer.cornerCurve = .continuous
        container.addSubview(label)
        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 30),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        return container
    }
}

extension FocusableActionButton {
    func setWatched(_ watched: Bool) {
        setAction(String(localized: "Watched"), systemImage: watched ? "checkmark.circle.fill" : "checkmark")
        accessibilityValue = watched ? String(localized: "On") : String(localized: "Off")
    }

    func setOnMyList(_ added: Bool) {
        setAction(String(localized: "My List"), systemImage: added ? "bookmark.fill" : "plus")
        accessibilityValue = added ? String(localized: "On") : String(localized: "Off")
    }
}

/// What the show page's Watched prompt says: the watched count, and only the
/// choices that would change an episode. Without counts it offers both.
struct ShowWatchPrompt: Equatable {
    struct Choice: Equatable {
        let title: String
        let markWatched: Bool
    }

    static let markWatched = Choice(title: String(localized: "Mark All Watched"), markWatched: true)
    static let markUnwatched = Choice(title: String(localized: "Mark All Unwatched"), markWatched: false)

    let message: String?
    let choices: [Choice]

    init(progress: ChildProgress?) {
        guard let progress, progress.total > 0, progress.unplayedOnly != true else {
            message = nil
            choices = [Self.markWatched, Self.markUnwatched]
            return
        }
        let total = progress.total
        let played = min(max(progress.played, 0), total)
        message = String(localized: "\(played) of \(total) episodes watched.")
        choices = (played < total ? [Self.markWatched] : []) + (played > 0 ? [Self.markUnwatched] : [])
    }
}
