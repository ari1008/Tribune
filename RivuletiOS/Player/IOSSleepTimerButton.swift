// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The player's moon: filled while playback is going to stop by itself.
struct IOSSleepTimerButton: View {
    @ObservedObject var timer: SleepTimer
    let playing: SleepTimer.Playing

    var body: some View {
        Menu {
            Section("Sleep Timer") { IOSSleepTimerChoices(timer: timer, playing: playing) }
        } label: {
            Image(systemName: timer.symbol)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
        }
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel("Sleep Timer")
        .accessibilityValue(timer.summary(playing: playing))
    }
}

struct IOSSleepTimerChoices: View {
    @ObservedObject var timer: SleepTimer
    let playing: SleepTimer.Playing

    var body: some View {
        ForEach(playing.choices, id: \.self) { choice in
            Toggle(isOn: Binding(get: { timer.choice == choice }, set: { _ in timer.choose(choice, playing: playing) })) {
                Text(SleepTimer.title(of: choice, playing: playing))
                if let detail = timer.detail(of: choice, playing: playing) { Text(detail) }
            }
        }
    }
}

/// A passing note at the top of the player.
struct IOSPlaybackNoticeView: View {
    let notice: PlaybackNotice

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: notice.symbol)
                .font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title).font(.callout.weight(.semibold))
                if let detail = notice.detail {
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: 420, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .padding(.top, 12)
        .padding(.horizontal, 16)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

extension View {
    /// Says when the last minute begins, over whatever plays.
    func sleepTimerNotice(_ timer: SleepTimer) -> some View {
        modifier(SleepTimerNotice(timer: timer))
    }
}

private struct SleepTimerNotice: ViewModifier {
    @ObservedObject var timer: SleepTimer
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if isShown {
                    IOSPlaybackNoticeView(notice: SleepTimer.lastMinuteNotice)
                        .foregroundStyle(.white)
                        .environment(\.colorScheme, .dark)
                        .allowsHitTesting(false)
                }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.9), value: isShown)
            .task(id: timer.isAboutToStop) {
                isShown = timer.isAboutToStop
                guard isShown else { return }
                AccessibilityNotification.Announcement(SleepTimer.lastMinuteNotice.title).post()
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { isShown = false }
            }
    }
}
