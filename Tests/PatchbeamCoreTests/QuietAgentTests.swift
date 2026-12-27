import Foundation
import Testing
@testable import PatchbeamCore

@Suite("Quiet agent notice")
struct QuietAgentTests {
    let start = Date(timeIntervalSinceReferenceDate: 0)

    @Test func appearsOnlyAfterTheThreshold() {
        #expect(QuietAgent.minutes(status: .running, lastEventAt: start, now: start.addingTimeInterval(179)) == nil)
        #expect(QuietAgent.minutes(status: .running, lastEventAt: start, now: start.addingTimeInterval(180)) == 3)
        #expect(QuietAgent.minutes(status: .running, lastEventAt: start, now: start.addingTimeInterval(459)) == 7)
    }

    @Test func staysSilentWhenTheAgentIsNotRunning() {
        let later = start.addingTimeInterval(3600)
        for status in CapsuleStatus.allCases where status != .running {
            #expect(QuietAgent.minutes(status: status, lastEventAt: start, now: later) == nil, "\(status)")
        }
        #expect(QuietAgent.minutes(status: .running, lastEventAt: nil, now: later) == nil)
    }
}
