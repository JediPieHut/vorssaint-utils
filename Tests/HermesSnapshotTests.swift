// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum HermesSnapshotTests {
    static func run(_ suite: TestSuite) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let valid = "https://gateway.example.test/snapshot"
        suite.expect(HermesSnapshotClient.endpoint(valid)?.absoluteString == valid, "accept a configured HTTPS snapshot URL")
        for invalid in ["", "http://gateway.example.test/snapshot", "https:///snapshot", "https://user:pass@gateway.example.test/snapshot", valid + "?secret=x", valid + "#fragment"] {
            suite.expect(HermesSnapshotClient.endpoint(invalid) == nil, "reject an invalid or credential-bearing URL")
        }
        let url = URL(string: valid)!
        let request = HermesSnapshotClient.request(for: url)
        suite.expect(request.httpMethod == "GET" && request.httpBody == nil && request.value(forHTTPHeaderField: "Authorization") == nil,
                     "snapshot request is read-only and has no credentials")

        let body = payload([
            row("root", status: "running", input: 20),
            row("root", status: "idle", input: 100, updated: 1_799_999_980),
            row("child", status: "running", input: 5, parent: "root"),
            row("waiting", status: "waiting", input: 10, cost: "null"),
            row("done", status: "completed", input: 15),
            row("idle", status: "idle", input: 0)
        ])
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        func decode(_ data: Data) -> HermesSnapshot? { try? HermesSnapshotClient.decode(data, response: response) }
        guard let first = decode(body) else { suite.expect(false, "valid v1 fixture decodes"); return }
        var state = HermesSnapshotState()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let local = AgentUsageRecord(provider: .claude, date: now, model: "test-model", project: "local",
                                     session: "root", tokens: AgentTokens(input: 6), cost: 0.1, savings: 0)
        let baseline = AgentUsageSummary.snapshot(records: [local], limits: [:], live: [], plans: [:],
                                                  providers: [.claude], now: now, calendar: calendar)
        func snapshot() -> AgentUsageSnapshot {
            var snapshot = baseline
            state.include(in: &snapshot, calendar: calendar)
            return snapshot
        }
        state.receive(first, now: now)
        let current = snapshot()
        let totals = current.usage(.today).byProvider[.hermes]
        suite.expect(current.live.map(\.id) == ["hermes:root"] && current.hermesWaiting.map(\.id) == ["hermes:waiting"],
                     "one running parent appears; a waiting session does not animate the live strip")
        suite.expect(totals?.tokens == AgentTokens(input: 50, cacheWrite: 5, cacheRead: 10, output: 15),
                     "latest unique session rows contribute all four counters, including independent child usage")
        suite.expect(totals?.requests == 0 && totals?.unpriced == 1 && current.burnRate[.hermes] == nil,
                     "snapshot counters do not imply request counts or burn rate, and null cost stays unknown")
        suite.expectClose(totals?.cost ?? -1, 0.8, "sum reported costs only")
        suite.expect(current.usage(.today).total.tokens.total == 86 && current.historyTotal.tokens.total == 86,
                     "providers with the same session ID remain separate; history and periods agree")
        state.receive(first, now: now)
        suite.expect(snapshot() == current, "repeated polls never add the same usage twice")

        state.receive(nil, now: now)
        suite.expect(snapshot().hermesStatus == .unavailable(lastSnapshot: now) && snapshot().live.isEmpty
                        && snapshot().hermesWaiting.isEmpty && snapshot().usage(.today) == current.usage(.today),
                     "poll failure removes stale tasks without dropping last-known usage")
        if let old = decode(payload([], generated: 1_799_999_990)) { state.receive(old, now: now) }
        suite.expect(snapshot().usage(.today) == current.usage(.today) && snapshot().live.isEmpty,
                     "a regressed snapshot does not bring back stale live status or erase newer totals")
        if let next = decode(payload([row("root", status: "completed", input: 7)])) { state.receive(next, now: now) }
        suite.expect(snapshot().live.isEmpty && snapshot().hermesStatus == .current(now)
                        && snapshot().usage(.today).byProvider[.hermes]?.tokens.input == 7,
                     "recovery replaces the old counters, including rewinds and removed rows")
        state.receive(first, now: now.addingTimeInterval(120))
        suite.expect(snapshot().hermesStatus == .unavailable(lastSnapshot: now) && snapshot().live.isEmpty,
                     "a stale successful HTTP response is not a live feed")
        for bad in [payload([], version: 2), payload([row("bad", status: "pending", input: 1)]),
                    payload([row("bad", status: "running", input: -1)]),
                    payload([row("bad", status: "running", input: Int.max)]),
                    payload([row("bad", status: "running", input: 1, updated: 1_800_000_100)]),
                    Data(repeating: 32, count: 4 * 1024 * 1024) + payload([]), Data("{".utf8)] {
            suite.expect(decode(bad) == nil, "reject invalid snapshots as a whole")
        }
        let unavailable = HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil, headerFields: nil)!
        suite.expect((try? HermesSnapshotClient.decode(body, response: unavailable)) == nil, "HTTP errors never become snapshots")
        lifecycle(suite, first: first)
    }

    private static func lifecycle(_ suite: TestSuite, first: HermesSnapshot) {
        let queue = DispatchQueue(label: "hermes.test")
        let a = URL(string: "https://first.example.test/snapshot")!
        let b = URL(string: "https://second.example.test/snapshot")!
        var completions: [@Sendable (HermesSnapshot?) -> Void] = []
        var destinations: [URL] = []
        var cancellations = 0
        let monitor = HermesSnapshotMonitor(queue: queue, now: { first.generatedAt }, fetch: { url, completion in
            destinations.append(url)
            completions.append(completion)
            return { cancellations += 1 }
        }, changed: {})
        queue.sync {
            monitor.configure(nil)
            suite.expect(destinations.isEmpty && monitor.state == nil, "disabled monitoring makes no request")
            monitor.configure(a)
            monitor.configure(a)
            suite.expect(destinations == [a], "saving the same endpoint leaves its pending GET alone")
            monitor.configure(b)
            suite.expect(destinations == [a, b] && cancellations == 1, "changing endpoint cancels the previous request")
            completions.first?(first)
        }
        queue.sync {
            suite.expect(monitor.state?.connection == .checking, "a late reply cannot cross endpoint changes")
            completions.last?(first)
        }
        queue.sync {
            suite.expect(monitor.state?.connection == .current(first.generatedAt), "current endpoint reply is accepted")
            monitor.pause()
            suite.expect(monitor.state?.connection == .checking, "pause hides live status until a refresh")
            monitor.configure(b)
            suite.expect(destinations == [a, b, b], "resuming fetches immediately")
            monitor.configure(nil)
            suite.expect(cancellations == 2 && monitor.state == nil, "disabling cancels polling and clears the snapshot")
            completions.last?(first)
        }
        queue.sync { suite.expect(monitor.state == nil, "a late reply cannot restore disabled data") }
    }

    private static func payload(_ rows: [String], version: Int = 1, generated: Int = 1_800_000_000) -> Data {
        Data("{\"version\":\(version),\"generated_at\":\(generated),\"sessions\":[\(rows.joined(separator: ","))]}".utf8)
    }

    private static func row(_ id: String, status: String, input: Int, updated: Int = 1_799_999_999,
                            parent: String? = nil, cost: String = "0.2") -> String {
        let parentID = parent.map { "\"\($0)\"" } ?? "null"
        return #"{"id":"\#(id)","title":"Test task","model":"test-model","started_at":1799999900,"updated_at":\#(updated),"status":"\#(status)","input_tokens":\#(input),"output_tokens":3,"cache_read_tokens":2,"cache_write_tokens":1,"cost_usd":\#(cost),"parent_id":\#(parentID)}"#
    }
}
