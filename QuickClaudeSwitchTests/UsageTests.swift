import Foundation
import Testing
@testable import QuickClaudeSwitch

@Test func parsesWindowsAndModelLimits() {
    let body = """
    {"five_hour": {"utilization": 42.0, "resets_at": "2026-12-05T18:00:00.123Z"},
     "seven_day": {"utilization": 65, "resets_at": "2026-12-09T10:00:00Z"},
     "seven_day_opus": null,
     "limits": [
       {"kind": "session", "percent": 42, "resets_at": "2026-12-05T18:00:00Z", "scope": {"model": null}},
       {"kind": "weekly_scoped", "percent": 91.5, "resets_at": 1796800000, "scope": {"model": {"display_name": "Fable"}}}
     ]}
    """
    let limits = UsageMeter.parse(Data(body.utf8))
    #expect(limits.map(\.name) == ["5ч", "Неделя", "Fable"])
    #expect(limits.map(\.percent) == [42, 65, 91.5])
    #expect(limits.allSatisfy { $0.resetsAt != nil })
    #expect(limits[2].resetsAt == Date(timeIntervalSince1970: 1796800000))
}

@Test func fallbackReadsLastSample() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "qcs-usage-\(UUID()).json")
    try #"{"version":2,"samples":[{"t":1000,"u":{"fh":1,"sd":2}},{"t":1796436955128,"u":{"fh":2,"sd":65}}]}"#
        .write(to: file, atomically: true, encoding: .utf8)
    let (limits, time) = try #require(UsageMeter.lastSample(file: file))
    #expect(limits.map(\.percent) == [2, 65])
    #expect(time == Date(timeIntervalSince1970: 1796436955.128))
}
