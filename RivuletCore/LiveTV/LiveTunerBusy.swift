// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//
//  LiveTunerBusy.swift
//  Rivulet
//
//  Tells a live source that is out of connections apart from one that is
//  broken, so the player can say so instead of walking its fallbacks into
//  the same refusal.
//

import Foundation

nonisolated enum LiveTunerBusy {

    /// Dispatcharr, once every provider connection is taken, holds a stream
    /// request about 3 s and then answers 503 with a JSON body:
    /// `{"error": "All active M3U profiles have reached maximum connection limits", ...}`.
    static func isBusyResponse(status: Int, body: Data) -> Bool {
        guard status == 503,
              let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let message = object["error"] as? String else { return false }
        return message.localizedCaseInsensitiveContains("maximum connection limits")
    }

    enum Refusal: Equatable, Sendable {
        case noTuner
        /// Any other answer without a stream, or none at all.
        case other
    }

    /// Asks the source once, after a live load failed, whether it refuses the stream (Aether reports a 503 only as
    /// "never opened"). Nil when it gives one. Reads the status and at most 4 KB, then cancels, so it doesn't hold the slot.
    static func refusal(of url: URL, headers: [String: String], session: URLSession = .shared) async -> Refusal? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        guard let (bytes, response) = try? await session.bytes(for: request) else { return Task.isCancelled ? nil : .other }
        defer { bytes.task.cancel() }
        guard let status = (response as? HTTPURLResponse)?.statusCode, status >= 400 else { return nil }
        guard status == 503 else { return .other }
        var body = Data()
        do {
            for try await byte in bytes {
                body.append(byte)
                if body.count >= 4096 { break }
            }
        } catch {
            // A truncated body still classifies on what arrived.
        }
        return isBusyResponse(status: status, body: body) ? .noTuner : .other
    }
}
