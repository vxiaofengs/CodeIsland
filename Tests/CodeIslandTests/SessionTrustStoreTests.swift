//
//  SessionTrustStoreTests.swift
//  CodeIslandTests
//
//  Created by huangxiaofeng on 2026/11/04.
//

import XCTest
@testable import CodeIsland

/// Session-wide "Always Allow" grants: kept across launches, ended with the
/// session, lapsed after maxAge.
final class SessionTrustStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "SessionTrustStoreTests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testAGrantSurvivesARelaunch() {
        SessionTrustStore(defaults: defaults).trust("s1")
        XCTAssertEqual(SessionTrustStore(defaults: defaults).ids, ["s1"])
    }

    func testForgettingASessionEndsItsGrantForGood() {
        let store = SessionTrustStore(defaults: defaults)
        store.trust("s1")
        store.trust("s2")
        store.forget("s1")
        XCTAssertEqual(store.ids, ["s2"])
        XCTAssertEqual(SessionTrustStore(defaults: defaults).ids, ["s2"])
    }

    func testAGrantLapsesAfterMaxAge() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        SessionTrustStore(defaults: defaults, now: { start }).trust("old")
        SessionTrustStore(defaults: defaults, now: { start.addingTimeInterval(60) }).trust("new")

        let later = start.addingTimeInterval(SessionTrustStore.maxAge + 30)
        XCTAssertEqual(SessionTrustStore(defaults: defaults, now: { later }).ids, ["new"])
        // The lapsed grant is gone from storage, not just hidden.
        let saved = defaults.dictionary(forKey: SessionTrustStore.defaultsKey) ?? [:]
        XCTAssertEqual(Set(saved.keys), ["new"])
    }

    func testWithoutDefaultsNothingIsSaved() {
        let store = SessionTrustStore(defaults: nil)
        store.trust("s1")
        XCTAssertEqual(store.ids, ["s1"])
        XCTAssertTrue(SessionTrustStore(defaults: nil).ids.isEmpty)
    }

    func testTestsNeverReachTheInstalledAppsGrants() {
        XCTAssertNil(SessionTrustStore.persistentDefaults)
    }
}
