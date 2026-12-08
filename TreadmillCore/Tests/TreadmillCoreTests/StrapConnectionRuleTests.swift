import Foundation
import Testing
@testable import TreadmillCore

private let t0 = Date(timeIntervalSince1970: 1_000_000)

@Test func strapIsWantedOnlyDuringAWalkWithTheTreadmillConnected() {
    let rule = StrapConnectionRule()
    #expect(rule.wantsStrap(walkIsActive: true, treadmillIsConnected: true))
    #expect(!rule.wantsStrap(walkIsActive: false, treadmillIsConnected: true))
    #expect(!rule.wantsStrap(walkIsActive: true, treadmillIsConnected: false))
    #expect(!rule.wantsStrap(walkIsActive: false, treadmillIsConnected: false))
}

@Test func strapIsLetGoAfter30SecondsWithoutSkinContact() {
    var rule = StrapConnectionRule()
    rule.sensorContact(false, at: t0)
    rule.tick(now: t0 + 29)
    #expect(rule.wantsStrap(walkIsActive: true, treadmillIsConnected: true))
    rule.tick(now: t0 + 30)
    #expect(!rule.wantsStrap(walkIsActive: true, treadmillIsConnected: true))
}

@Test func lateContactReportAlsoLetsTheStrapGo() {
    var rule = StrapConnectionRule()
    rule.sensorContact(false, at: t0)
    rule.sensorContact(false, at: t0 + 31)
    #expect(!rule.wantsStrap(walkIsActive: true, treadmillIsConnected: true))
}

@Test func contactComingBackRestartsTheCount() {
    var rule = StrapConnectionRule()
    rule.sensorContact(false, at: t0)
    rule.sensorContact(true, at: t0 + 20)
    rule.sensorContact(false, at: t0 + 25)
    rule.tick(now: t0 + 50)
    #expect(rule.wantsStrap(walkIsActive: true, treadmillIsConnected: true))
    rule.tick(now: t0 + 55)
    #expect(!rule.wantsStrap(walkIsActive: true, treadmillIsConnected: true))
}

@Test func strapDisconnectingStopsTheCount() {
    var rule = StrapConnectionRule()
    rule.sensorContact(false, at: t0)
    rule.strapDisconnected()
    rule.tick(now: t0 + 60)
    #expect(rule.wantsStrap(walkIsActive: true, treadmillIsConnected: true))
}

@Test func beltStartingAgainAllowsTheStrapBack() {
    var rule = StrapConnectionRule()
    rule.sensorContact(false, at: t0)
    rule.tick(now: t0 + 30)
    #expect(!rule.wantsStrap(walkIsActive: true, treadmillIsConnected: true))
    rule.beltStartedMoving()
    #expect(rule.wantsStrap(walkIsActive: true, treadmillIsConnected: true))
}
