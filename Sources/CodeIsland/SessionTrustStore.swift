//
//  SessionTrustStore.swift
//  CodeIsland
//
//  Created by huangxiaofeng on 2026/11/04.
//

import Foundation

/// The sessions the user trusted with session-wide "Always Allow", kept
/// across launches of the island.
///
/// Kept in memory only, a grant died with the app: every update, every
/// rebuild, every relaunch put the user's trusted sessions back to asking,
/// while the sessions themselves were still running. Saved, a grant lasts as
/// long as its session. A session that ends while the island is not running
/// never gets to take its grant away, so a grant also lapses after `maxAge`.
final class SessionTrustStore {
    static let defaultsKey = "sessionWideTrust_v1"
    /// Longer than any working session; short enough that a session id an
    /// agent might one day reuse starts from asking again.
    static let maxAge: TimeInterval = 7 * 24 * 60 * 60

    /// Where the grants are saved; nil keeps them in memory (tests, an
    /// isolated launch — neither may touch the installed app's grants).
    static var persistentDefaults: UserDefaults? {
        RuntimeEnvironment.isRunningTests || RuntimeEnvironment.isIsolated ? nil : .standard
    }

    private let defaults: UserDefaults?
    private let now: () -> Date
    /// Session id → when it was trusted.
    private var trustedAt: [String: Date]

    init(defaults: UserDefaults?, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        let saved = defaults?.dictionary(forKey: Self.defaultsKey) as? [String: Double] ?? [:]
        let cutoff = now().addingTimeInterval(-Self.maxAge)
        trustedAt = saved
            .mapValues { Date(timeIntervalSince1970: $0) }
            .filter { $0.value > cutoff }
        if trustedAt.count != saved.count { save() }
    }

    var ids: Set<String> { Set(trustedAt.keys) }

    func trust(_ sessionId: String) {
        trustedAt[sessionId] = now()
        save()
    }

    func forget(_ sessionId: String) {
        guard trustedAt.removeValue(forKey: sessionId) != nil else { return }
        save()
    }

    private func save() {
        defaults?.set(trustedAt.mapValues(\.timeIntervalSince1970), forKey: Self.defaultsKey)
    }
}
