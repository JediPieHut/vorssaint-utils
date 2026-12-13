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
        suite.expect(current.hermesSessions.active.map(\.id) == ["waiting", "root"]
                        && current.hermesSessions.children(of: "root").map(\.id) == ["child"]
                        && current.hermesSessions.recent.map(\.id) == ["done", "idle"],
                     "conversation lists put waits first and keep children linked to their parent")
        suite.expect(current.hermesSessions.session("root")?.project == "Example project"
                        && current.hermesSessions.session("child")?.tokens.input == 5,
                     "the named project and child tokens remain separate from parent usage")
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
        suite.expect(snapshot().hermesSessions.active.isEmpty && snapshot().hermesSessions.session("root") != nil,
                     "retain last-known conversation detail without claiming stale work is active")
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
        inbox(suite)
        reviewContract(suite, response: response, unavailable: unavailable, baseline: baseline, calendar: calendar)
    }

    private static func inbox(_ suite: TestSuite) {
        let url = URL(string: "https://GATEWAY.example.test:8443/v1/snapshot")!
        let origin = HermesControl.origin(for: url)
        let key = "https://gateway.example.test:8443"
        suite.expect(origin?.absoluteString == key && HermesControl.optedInOrigin(snapshot: url, consent: key) == origin,
                     "control paths and consent use the canonical HTTPS origin, including port")
        suite.expect(HermesControl.optedInOrigin(snapshot: url, consent: "https://gateway.example.test") == nil
                        && HermesControl.optedInOrigin(snapshot: url, consent: "") == nil,
                     "no interaction without opt-in for this exact origin")
        suite.expect(HermesControl.origin(for: URL(string: "http://gateway.example.test/v1/snapshot")!) == nil,
                     "bearer requests never use cleartext")
        suite.expect(HermesControl.origin(for: URL(string: "https://gateway.example.test:443/snapshot")!)?.absoluteString
                        == "https://gateway.example.test", "explicit default HTTPS port matches implicit port")
        guard let origin else { return }
        let get = HermesControl.inboxRequest(origin: origin, token: "fixture-token")
        suite.expect(get?.url?.absoluteString == key + "/v1/inbox" && get?.httpMethod == "GET"
                        && get?.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-token"
                        && HermesControl.inboxRequest(origin: origin, token: "unsafe\r\nheader") == nil,
                     "inbox is a GET on the same origin with a validated bearer token")
        let bytes = Data(#"{"version":1,"capabilities":["approval","clarify","reply","future"],"requests":[{"session_id":"session","request_id":"req","kind":"approval","text":"Run the sample step?","choices":["once","deny","always"]},{"session_id":"other","request_id":"req","kind":"clarify","text":"Choose a colour","choices":["Blue","Green"]}]}"#.utf8)
        guard let inbox = HermesControl.decodeInbox(bytes), let pending = inbox.requests.first else {
            suite.expect(false, "inbox v1 accepts unknown capabilities without enabling them"); return
        }
        let approve = inbox.response(to: pending, answer: "once")
        let post = approve.flatMap { HermesControl.responseRequest(origin: origin, token: "fixture-token", response: $0) }
        let json = post?.httpBody.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: String] }
        suite.expect(post?.url?.absoluteString == key + "/v1/respond" && post?.httpMethod == "POST"
                        && post?.value(forHTTPHeaderField: "Origin") == key
                        && json == ["session_id": "session", "request_id": "req", "kind": "approval", "answer": "once"],
                     "approval submits exactly the correlated response to the same origin")
        suite.expect(inbox.response(to: pending, answer: "always") == nil && inbox.response(to: pending, answer: "deny") != nil,
                     "only once and deny can be submitted, even if the API advertises another choice")
        suite.expect(inbox.response(to: inbox.requests[1], answer: "Blue")?.answer == "Blue"
                        && inbox.response(to: inbox.requests[1], answer: "Red") == nil,
                     "clarification with choices sends an exact choice")
        let freeText = Data(#"{"version":1,"capabilities":["clarify","steer"],"requests":[{"session_id":"a","request_id":"b","kind":"clarify","text":"Which note?","choices":[]}]}"#.utf8)
        if let open = HermesControl.decodeInbox(freeText), let question = open.requests.first {
            suite.expect(open.response(to: question, answer: "The second one")?.requestID == "b"
                            && open.response(to: question, answer: "\n") == nil,
                         "open questions accept nonblank free text")
            suite.expect(open.message(to: "a", kind: .steer, answer: "Use a darker shade")?.requestID == ""
                            && open.response(to: pending, answer: "once") == nil,
                         "steer is explicit and an old approval cannot cross inbox readings")
        } else { suite.expect(false, "inbox decodes an open question") }
        let repeated = Data(#"{"version":1,"capabilities":["approval"],"requests":[{"session_id":"a","request_id":"b","kind":"approval","text":"First?","choices":[]},{"session_id":"a","request_id":"b","kind":"approval","text":"Second?","choices":[]}]}"#.utf8)
        suite.expect(HermesControl.decodeInbox(repeated) == nil, "conflicting request identities fail closed")
        let blank = Data(#"{"version":1,"capabilities":["approval"],"requests":[{"session_id":"a","request_id":"b","kind":"approval","text":" ","choices":[]}]}"#.utf8)
        suite.expect(HermesControl.decodeInbox(blank) == nil, "an approval with no visible prompt cannot be acted on")
        let reply = inbox.message(to: "session", kind: .reply, answer: " follow up ")
        suite.expect(reply?.requestID == "" && reply?.answer == " follow up "
                        && inbox.message(to: "session", kind: .steer, answer: "no") == nil
                        && inbox.message(to: "session", kind: .reply, answer: " \n") == nil,
                     "quick replies require a capability and nonblank text, and send an empty request ID")
        suite.expect(inbox.message(to: "session", kind: .reply, answer: String(repeating: "a", count: 8_000)) != nil
                        && inbox.message(to: "session", kind: .reply, answer: String(repeating: "\"", count: 4_500)) == nil,
                     "apply the server's full JSON-body limit after escaping, not to the draft alone")
        suite.expect(HermesControl.confirmed(Data(#"{"ok":true}"#.utf8))
                        && !HermesControl.confirmed(Data(#"{"ok":false}"#.utf8))
                        && !HermesControl.confirmed(Data(#"{"ok":1}"#.utf8)),
                     "only an explicit JSON Boolean confirmation counts as success")
        if let post, let get {
            let session = URLSession(configuration: .ephemeral)
            let delegate = HermesSnapshotClient()
            let task = session.dataTask(with: post)
            for destination in [get, URLRequest(url: URL(string: "https://second.example.test/v1/respond")!)] {
                let redirect = HTTPURLResponse(url: post.url!, statusCode: 307, httpVersion: nil, headerFields: nil)!
                delegate.urlSession(session, task: task, willPerformHTTPRedirection: redirect, newRequest: destination) { next in
                    suite.expect(next == nil, "never follow a same-origin or cross-origin redirect")
                }
            }
            task.cancel()
            session.invalidateAndCancel()
        }
    }

    private static func reviewContract(_ suite: TestSuite, response: HTTPURLResponse, unavailable: HTTPURLResponse,
                                       baseline: AgentUsageSnapshot, calendar: Calendar) {
        let rows = [row("root", status: "running", input: 20, turn: "1799999998.5"),
                    row("child", status: "running", input: 5, parent: "root"),
                    row("grandchild", status: "running", input: 5, parent: "child"),
                    row("waiting", status: "waiting", input: 10),
                    row("other", status: "running", input: 10)]
        func decode(_ data: Data, _ http: HTTPURLResponse = response) -> HermesSnapshot? {
            try? HermesSnapshotClient.decode(data, response: http)
        }
        var state = HermesSnapshotState()
        func apply(_ value: HermesSnapshot?) -> AgentUsageSnapshot {
            state.receive(value, now: baseline.now)
            var snapshot = baseline
            state.include(in: &snapshot, calendar: calendar)
            return snapshot
        }
        let current = apply(decode(payload(rows, partial: "true")))
        let tasks = current.nowTasks(providers: [.hermes])
        suite.expect(tasks.count == 3 && tasks.first?.session.id == "hermes:waiting" && tasks.first?.waiting == true,
                     "waiting is visible ahead of two running tasks, without joining the live strip")
        suite.expect(current.hermesGroupedRunningCount == 2, "running children and grandchildren remain visible as a count")
        suite.expect(current.live.first { $0.id == "hermes:root" }?.turnStart == Date(timeIntervalSince1970: 1_799_999_998.5),
                     "live elapsed starts at the fractional turn timestamp")
        suite.expect(current.live.first { $0.id == "hermes:other" }?.turnStart == nil,
                     "legacy snapshots do not present session age as elapsed turn time")
        suite.expect(current.hermesHistoryPartial && current.usage(.today).byProvider[.hermes]?.tokens.input == 50,
                     "partial history is explicit and still includes each child's own counters")
        let down = apply(decode(payload([], partial: "false"), unavailable))
        suite.expect(down.hermesStatus == .unavailable(lastSnapshot: baseline.now) && down.hermesHistoryPartial
                        && down.hermesGroupedRunningCount == 0 && down.nowTasks(providers: [.hermes]).isEmpty
                        && down.usage(.today) == current.usage(.today),
                     "HTTP 503 keeps the previous partial usage, not the previous tasks")
        suite.expect(!apply(decode(payload(rows, partial: "false"))).hermesHistoryPartial
                        && !apply(decode(payload(rows))).hermesHistoryPartial,
                     "both false and an omitted flag clear the warning on recovery")
        suite.expect(decode(payload([row("brand-new", status: "running", input: 1, turn: "1800000000.75")])) != nil,
                     "accept a turn starting in the same whole second as the host's rounded generation time")
        for invalid in ["1799999800", "1800000001", #""1799999998""#] {
            suite.expect(decode(payload([row("bad", status: "running", input: 1, turn: invalid)])) == nil,
                         "reject turn times before session start, after generation, or with the wrong type")
        }
        suite.expect(decode(payload([], partial: #""true""#)) == nil, "reject a non-Boolean partial flag")
        let maxRows = (0..<4256).map { row("session-\($0)", status: "completed", input: 1) }
        let maxBody = payload(maxRows)
        let cap = 4 * 1024 * 1024
        let padded = maxBody + Data(repeating: 32, count: cap - maxBody.count)
        suite.expect(decode(padded)?.sessions.count == 4256, "accept the host's maximum row count at the byte limit")
        suite.expect(decode(payload(maxRows + [rows[0]])) == nil && decode(padded + Data([32])) == nil,
                     "reject a single row or byte above the limits")
        let cycle = [row("a", status: "running", input: 1, parent: "b"),
                     row("b", status: "running", input: 1, parent: "a")]
        let ungrouped = apply(decode(payload(cycle)))
        suite.expect(ungrouped.live.count == 2 && ungrouped.hermesGroupedRunningCount == 0,
                     "a malformed cycle cannot hide all running work")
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

    private static func payload(_ rows: [String], version: Int = 1, generated: Int = 1_800_000_000,
                                partial: String? = nil) -> Data {
        let coverage = partial.map { ",\"history_partial\":\($0)" } ?? ""
        return Data("{\"version\":\(version),\"generated_at\":\(generated)\(coverage),\"sessions\":[\(rows.joined(separator: ","))]}".utf8)
    }

    private static func row(_ id: String, status: String, input: Int, updated: Int = 1_799_999_999,
                            parent: String? = nil, cost: String = "0.2", turn: String? = nil) -> String {
        let parentID = parent.map { "\"\($0)\"" } ?? "null"
        let timing = turn.map { ",\"turn_started_at\":\($0)" } ?? ""
        let project = id == "root" ? #", "project":"Example project""# : ""
        return #"{"id":"\#(id)","title":"Test task","model":"test-model","started_at":1799999900,"updated_at":\#(updated),"status":"\#(status)","input_tokens":\#(input),"output_tokens":3,"cache_read_tokens":2,"cache_write_tokens":1,"cost_usd":\#(cost),"parent_id":\#(parentID)\#(timing)\#(project)}"#
    }
}
