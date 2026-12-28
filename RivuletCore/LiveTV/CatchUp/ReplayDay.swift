// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A day of what a channel kept.
nonisolated struct ReplayDay: Identifiable, Hashable, Sendable {
    /// Its first moment.
    let start: Date
    /// The latest first, as it is what most people come back for.
    let programs: [UnifiedProgram]
    var id: Date { start }

    /// The days `archive` still holds, today first. A programme belongs to the day it starts on.
    static func days(of programs: [UnifiedProgram], archive: ChannelArchive, now: Date, calendar: Calendar = .current) -> [ReplayDay] {
        let kept = programs.filter { $0.isRealProgramme && archive.covers($0.startTime, now: now) }
        return Dictionary(grouping: kept) { calendar.startOfDay(for: $0.startTime) }
            .map { ReplayDay(start: $0, programs: $1.sorted { $0.startTime > $1.startTime }) }
            .sorted { $0.start > $1.start }
    }

    func title(now: Date = Date(), calendar: Calendar = .current) -> String {
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)
        return if calendar.isDate(start, inSameDayAs: now) {
            String(localized: "Today")
        } else if yesterday.map({ calendar.isDate(start, inSameDayAs: $0) }) == true {
            String(localized: "Yesterday")
        } else {
            start.formatted(.dateTime.weekday(.wide).day()).localizedCapitalized
        }
    }
}
