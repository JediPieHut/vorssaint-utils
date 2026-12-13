// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct HermesSnapshot: Decodable, Equatable {
    enum Status: String, Decodable { case running, idle, completed, waiting }

    struct Session: Decodable, Equatable, Identifiable {
        let id: String
        let title: String
        let model: String
        let project: String?
        let startedAt: Date
        let updatedAt: Date
        let turnStartedAt: Date?
        let status: Status
        let inputTokens: Int
        let outputTokens: Int
        let cacheReadTokens: Int
        let cacheWriteTokens: Int
        let costUsd: Double?
        let parentId: String?

        var tokens: AgentTokens {
            AgentTokens(input: inputTokens, cacheWrite: cacheWriteTokens, cacheRead: cacheReadTokens, output: outputTokens)
        }
        var live: AgentLiveSession {
            AgentLiveSession(id: "hermes:" + id, provider: .hermes, started: turnStartedAt ?? startedAt,
                             lastActivity: updatedAt, model: model, project: title, tokens: tokens, cost: costUsd ?? 0,
                             hasKnownCost: costUsd != nil, hasKnownTurnStart: turnStartedAt != nil)
        }
        var valid: Bool {
            // Bound counters before adding them to the shared, Int-based summaries.
            let counters = [inputTokens, outputTokens, cacheReadTokens, cacheWriteTokens]
            return !id.isEmpty && id != parentId && startedAt.timeIntervalSince1970 >= 0 && updatedAt >= startedAt
                && counters.allSatisfy { (0...1_000_000_000_000).contains($0) }
                && (costUsd.map { (0...1_000_000_000).contains($0) } ?? true)
        }
    }

    let version: Int
    let generatedAt: Date
    let historyPartial: Bool?
    let sessions: [Session]
}

/// A session's counters belong only to that session, even in a delegation tree.
struct HermesConversations: Equatable {
    typealias Session = HermesSnapshot.Session
    private let byID: [String: Session]
    private let byParent: [String: [Session]]
    let active: [Session]
    let recent: [Session]
    let waiting: [Session]
    let isCurrent: Bool

    init(_ sessions: [Session] = [], isCurrent: Bool = false) {
        self.isCurrent = isCurrent
        let sorted = sessions.sorted { a, b in a.updatedAt == b.updatedAt ? a.id < b.id : a.updatedAt > b.updatedAt }
        let index = Dictionary(uniqueKeysWithValues: sorted.map { ($0.id, $0) })
        let children = Dictionary(grouping: sorted.filter { $0.parentId != nil }, by: { $0.parentId ?? "" })
        byID = index
        byParent = children
        waiting = isCurrent ? sorted.filter { $0.status == .waiting } : []
        let live = Set((isCurrent ? sorted.filter { $0.status == .running || $0.status == .waiting } : []).map(\.id))

        func reachable(from roots: [Session], within allowed: Set<String>) -> Set<String> {
            var visited = Set(roots.map(\.id))
            var stack = roots
            while let row = stack.popLast() {
                for child in children[row.id] ?? [] where allowed.contains(child.id) && visited.insert(child.id).inserted {
                    stack.append(child)
                }
            }
            return visited
        }

        let liveRows = sorted.filter { live.contains($0.id) }
        let liveRoots = liveRows.filter { !live.contains($0.parentId ?? "") }
        let reachableLive = reachable(from: liveRoots, within: live)
        let visibleLive = liveRows.filter { !live.contains($0.parentId ?? "") || !reachableLive.contains($0.id) }
        active = visibleLive.filter { $0.status == .waiting } + visibleLive.filter { $0.status != .waiting }

        let allIDs = Set(index.keys)
        let reachableRows = reachable(from: sorted.filter { !allIDs.contains($0.parentId ?? "") } + active, within: allIDs)
        recent = sorted.filter { !live.contains($0.id) && (!allIDs.contains($0.parentId ?? "") || !reachableRows.contains($0.id)) }
    }

    func session(_ id: String) -> Session? { byID[id] }
    func children(of id: String) -> [Session] { byParent[id] ?? [] }
}

enum HermesControl {
    enum Kind: String, Codable { case approval, clarify, reply, steer }

    struct Pending: Decodable, Equatable, Identifiable {
        struct ID: Hashable { let session: String; let request: String }
        let sessionID: String
        let requestID: String
        let kind: Kind
        let text: String
        let choices: [String]
        var id: ID { ID(session: sessionID, request: requestID) }

        enum CodingKeys: String, CodingKey {
            case sessionID = "session_id", requestID = "request_id", kind, text, choices
        }
    }

    struct Response: Encodable, Equatable {
        let sessionID: String
        let requestID: String
        let kind: Kind
        let answer: String

        enum CodingKeys: String, CodingKey {
            case sessionID = "session_id", requestID = "request_id", kind, answer
        }

        fileprivate var encodedBody: Data? {
            // The feed applies the limit to the JSON body, including string escapes.
            guard let body = try? JSONEncoder().encode(self), body.count <= 8_192 else { return nil }
            return body
        }
    }

    struct Inbox: Decodable, Equatable {
        let version: Int
        let requests: [Pending]
        private let capabilities: [String]

        func allows(_ kind: Kind) -> Bool { capabilities.contains(kind.rawValue) }

        func response(to pending: Pending, answer: String) -> Response? {
            guard requests.contains(pending), allows(pending.kind), HermesControl.validAnswer(answer) else { return nil }
            switch pending.kind {
            case .approval: guard answer == "once" || answer == "deny" else { return nil }
            case .clarify: guard pending.choices.isEmpty || pending.choices.contains(answer) else { return nil }
            case .reply, .steer: return nil
            }
            let response = Response(sessionID: pending.sessionID, requestID: pending.requestID, kind: pending.kind, answer: answer)
            return response.encodedBody != nil ? response : nil
        }

        func message(to sessionID: String, kind: Kind, answer: String) -> Response? {
            guard (kind == .reply || kind == .steer), allows(kind), HermesControl.validID(sessionID),
                  HermesControl.validAnswer(answer) else { return nil }
            let response = Response(sessionID: sessionID, requestID: "", kind: kind, answer: answer)
            return response.encodedBody != nil ? response : nil
        }
    }

    private static let maxInbox = 256 * 1024
    private static let maxConfirmation = 4 * 1024

    static func origin(for snapshot: URL) -> URL? {
        guard let source = URLComponents(url: snapshot, resolvingAgainstBaseURL: false),
              source.scheme?.lowercased() == "https", let host = source.encodedHost,
              !host.isEmpty, source.user == nil, source.password == nil, source.query == nil, source.fragment == nil,
              source.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.encodedHost = host.lowercased()
        parts.port = source.port == 443 ? nil : source.port
        return parts.url
    }

    static func optedInOrigin(snapshot: URL?, consent: String) -> URL? {
        guard let origin = snapshot.flatMap(origin(for:)), origin.absoluteString == consent else { return nil }
        return origin
    }

    static func validToken(_ token: String) -> Bool {
        !token.isEmpty && token.utf8.count <= 4_096 && token.utf8.allSatisfy { (33...126).contains($0) }
    }

    private static func validID(_ value: String) -> Bool {
        (1...256).contains(value.utf8.count) && value.utf8.allSatisfy { (33...126).contains($0) }
    }

    private static func validAnswer(_ answer: String) -> Bool {
        answer.utf8.count <= 8_192 && !answer.utf8.contains(0)
            && !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func request(origin: URL, path: String, token: String) -> URLRequest? {
        guard Self.origin(for: origin)?.absoluteString == origin.absoluteString, validToken(token),
              var parts = URLComponents(url: origin, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = path
        guard let url = parts.url else { return nil }
        var request = HermesSnapshotClient.request(for: url)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        return request
    }

    static func inboxRequest(origin: URL, token: String) -> URLRequest? {
        request(origin: origin, path: "/v1/inbox", token: token)
    }

    static func responseRequest(origin: URL, token: String, response: Response) -> URLRequest? {
        guard var request = request(origin: origin, path: "/v1/respond", token: token),
              let body = response.encodedBody else { return nil }
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(origin.absoluteString, forHTTPHeaderField: "Origin")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    static func decodeInbox(_ data: Data) -> Inbox? {
        guard data.count <= maxInbox, let inbox = try? JSONDecoder().decode(Inbox.self, from: data),
              inbox.version == 1, inbox.requests.count <= 256,
              Set(inbox.requests.map(\.id)).count == inbox.requests.count,
              inbox.requests.allSatisfy({ row in
                  validID(row.sessionID) && validID(row.requestID) && (row.kind == .approval || row.kind == .clarify)
                      && !row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      && row.choices.count <= 64
              }) else { return nil }
        return inbox
    }

    static func confirmed(_ data: Data) -> Bool {
        struct Confirmation: Decodable { let ok: Bool }
        guard data.count <= maxConfirmation else { return false }
        return (try? JSONDecoder().decode(Confirmation.self, from: data))?.ok == true
    }

    static func fetchInbox(origin: URL, token: String) async -> Inbox? {
        guard let request = inboxRequest(origin: origin, token: token) else { return nil }
        return await HermesSnapshotClient.send(request, maximumBytes: maxInbox).flatMap(decodeInbox)
    }

    static func send(_ response: Response, origin: URL, token: String) async -> Bool {
        guard let request = responseRequest(origin: origin, token: token, response: response),
              let data = await HermesSnapshotClient.send(request, maximumBytes: maxConfirmation) else { return false }
        return confirmed(data)
    }
}

/// Each task owns a bounded buffer. The lock also covers registration before
/// a newly created task is resumed on URLSession's delegate queue.
final class HermesSnapshotClient: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private static let maximumBytes = 4 * 1024 * 1024
    private static let maximumSessions = 4_256
    private enum Failure: Error { case invalidSnapshot }
    private struct Download {
        let maximumBytes: Int
        let completion: @Sendable (Data?, URLResponse?) -> Void
        var data = Data()
        var overflow = false
    }
    private let lock = NSLock()
    private var downloads: [Int: Download] = [:]

    static func endpoint(_ value: String) -> URL? {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: value), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil else { return nil }
        return parts.url
    }

    static func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        return request
    }

    static func decode(_ data: Data, response: URLResponse?) throws -> HermesSnapshot {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= maximumBytes else {
            throw Failure.invalidSnapshot
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .secondsSince1970
        let snapshot = try decoder.decode(HermesSnapshot.self, from: data)
        // The host rounds generated_at down to whole seconds, but preserves
        // fractional turn times. A turn in that same second is valid.
        let generated = snapshot.generatedAt.timeIntervalSince1970
        guard snapshot.version == 1, snapshot.generatedAt.timeIntervalSince1970 > 0,
              snapshot.sessions.count <= maximumSessions, snapshot.sessions.allSatisfy({ row in
                  row.valid && row.updatedAt <= snapshot.generatedAt.addingTimeInterval(60)
                      && (row.turnStartedAt.map {
                          $0 >= row.startedAt && ($0 <= snapshot.generatedAt || $0.timeIntervalSince1970.rounded(.down) == generated)
                      } ?? true)
              }) else {
            throw Failure.invalidSnapshot
        }
        return snapshot
    }

    private static let delegate = HermesSnapshotClient()
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 10
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }()

    static func fetch(from url: URL, completion: @escaping @Sendable (HermesSnapshot?) -> Void) -> URLSessionDataTask {
        start(request(for: url), maximumBytes: maximumBytes) { data, response in
            completion(data.flatMap { try? decode($0, response: response) })
        }
    }

    fileprivate static func send(_ request: URLRequest, maximumBytes: Int) async -> Data? {
        guard !Task.isCancelled else { return nil }
        let stream = AsyncStream<Data?> { continuation in
            let task = start(request, maximumBytes: maximumBytes) { data, _ in
                continuation.yield(data)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        var iterator = stream.makeAsyncIterator()
        return await iterator.next() ?? nil
    }

    private static func start(_ request: URLRequest, maximumBytes: Int,
                              completion: @escaping @Sendable (Data?, URLResponse?) -> Void) -> URLSessionDataTask {
        let task = session.dataTask(with: request)
        delegate.lock.withLock {
            delegate.downloads[task.taskIdentifier] = Download(maximumBytes: maximumBytes, completion: completion)
        }
        task.resume()
        return task
    }

    // Use only the configured destination. In particular, never follow a downgrade to HTTP.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let limit = lock.withLock { downloads[dataTask.taskIdentifier]?.maximumBytes ?? 0 }
        let acceptable = (response as? HTTPURLResponse)?.statusCode == 200 && limit > 0
            && response.expectedContentLength <= Int64(limit)
        completionHandler(acceptable ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        let accepted = lock.withLock {
            let id = dataTask.taskIdentifier
            guard downloads[id]?.overflow == false, let count = downloads[id]?.data.count,
                  let limit = downloads[id]?.maximumBytes else { return false }
            guard chunk.count <= limit - count else {
                downloads[id]?.overflow = true
                return false
            }
            downloads[id]?.data.append(chunk)
            return true
        }
        if !accepted { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let download = lock.withLock({ downloads.removeValue(forKey: task.taskIdentifier) }) else { return }
        let ok = error == nil && !download.overflow && (task.response as? HTTPURLResponse)?.statusCode == 200
        download.completion(ok ? download.data : nil, task.response)
    }
}

/// The latest complete snapshot is authoritative; polls are never appended as usage.
struct HermesSnapshotState: Equatable {
    enum Connection: Equatable {
        case checking
        case current(Date)
        case unavailable(lastSnapshot: Date?)
    }

    private static let freshness: TimeInterval = 60
    private let endpoint: URL?
    private var reading: HermesSnapshot?
    private(set) var connection: Connection = .checking

    init(endpoint: URL? = nil) { self.endpoint = endpoint }

    mutating func suspend() { connection = .checking }

    mutating func receive(_ next: HermesSnapshot?, now: Date) {
        guard let next, abs(now.timeIntervalSince(next.generatedAt)) <= Self.freshness,
              next.generatedAt >= (reading?.generatedAt ?? .distantPast) else {
            connection = .unavailable(lastSnapshot: reading?.generatedAt)
            return
        }
        reading = next
        connection = .current(next.generatedAt)
    }

    func include(in result: inout AgentUsageSnapshot, calendar: Calendar) {
        result.seen.insert(.hermes)
        result.hermesEndpoint = endpoint
        result.hermesStatus = connection
        guard let reading else { return }
        result.hermesHistoryPartial = reading.historyPartial == true
        var unique: [String: HermesSnapshot.Session] = [:]
        for row in reading.sessions where row.updatedAt >= (unique[row.id]?.updatedAt ?? .distantPast) {
            unique[row.id] = row
        }
        let rows = unique.values.sorted { $0.id < $1.id }
        let now = result.now
        let isCurrent: Bool
        if case .current = connection, abs(now.timeIntervalSince(reading.generatedAt)) <= Self.freshness {
            isCurrent = true
            let running = rows.filter { $0.status == .running }
            let grouped = Self.groupedChildren(in: running)
            result.hermesGroupedRunningCount = grouped.count
            result.live = (result.live + running.filter { !grouped.contains($0.id) }.map(\.live))
                .sorted { ($0.started, $0.id) < ($1.started, $1.id) }
            result.hermesWaiting = rows.filter { $0.status == .waiting }.map(\.live).sorted { $0.started < $1.started }
        } else {
            isCurrent = false
            if case .current = connection { result.hermesStatus = .unavailable(lastSnapshot: reading.generatedAt) }
        }
        result.hermesSessions = HermesConversations(rows, isCurrent: isCurrent)
        result.lastActivity[.hermes] = rows.map(\.updatedAt).max().map { min($0, now) }

        // The feed has cumulative session totals, not per-request timestamps
        // or a request count. Attribute each total to its last activity.
        let records = rows.compactMap { row -> AgentUsageRecord? in
            guard row.tokens.total > 0 || (row.costUsd ?? 0) > 0 else { return nil }
            return AgentUsageRecord(provider: .hermes, date: min(row.updatedAt, now), model: row.model,
                                    project: "", session: row.id, requests: 0, tokens: row.tokens,
                                    cost: row.costUsd, savings: 0, reportedCost: row.costUsd != nil)
        }
        let remote = AgentUsageSummary.snapshot(records: records, limits: [:], live: [], plans: [:],
                                                 providers: [.hermes], now: now, calendar: calendar)
        for index in result.days.indices { result.days[index].byProvider[.hermes] = remote.days[index].byProvider[.hermes] }
        for index in result.hours.indices { result.hours[index].byProvider[.hermes] = remote.hours[index].byProvider[.hermes] }
        // A cumulative snapshot doesn't tell us the current burn rate.
        for period in AgentPeriod.allCases {
            let addition = remote.usage(period)
            guard let totals = addition.byProvider[.hermes] else { continue }
            var usage = result.usage(period)
            usage.total += totals
            usage.byProvider[.hermes] = totals
            usage.models = AgentUsageSummary.sorted(usage.models + addition.models, byCost: usage.fullyPriced)
            // When any cost is unknown, both rankings switch to token counts.
            usage.projects = AgentUsageSummary.sorted(usage.projects, byCost: usage.fullyPriced)
            result.periods[period] = usage
        }
    }

    /// Walk only from visible roots, so a malformed parent cycle hides no work.
    private static func groupedChildren(in running: [HermesSnapshot.Session]) -> Set<String> {
        let ids = Set(running.map(\.id))
        var children: [String: [String]] = [:]
        var roots: [String] = []
        for row in running {
            if let parent = row.parentId, ids.contains(parent) {
                children[parent, default: []].append(row.id)
            } else {
                roots.append(row.id)
            }
        }
        var grouped: Set<String> = []
        while let parent = roots.popLast() {
            for child in children[parent] ?? [] where grouped.insert(child).inserted { roots.append(child) }
        }
        return grouped
    }
}

/// Lives on the agent usage queue. URLSession hands results back to that queue.
final class HermesSnapshotMonitor: @unchecked Sendable {
    typealias Fetch = (URL, @escaping @Sendable (HermesSnapshot?) -> Void) -> () -> Void

    private let queue: DispatchQueue
    private let now: () -> Date
    private let fetch: Fetch
    private let changed: () -> Void
    private var endpoint: URL?
    private var generation = 0
    private var timer: DispatchSourceTimer?
    private var cancelRequest: (() -> Void)?
    private(set) var state: HermesSnapshotState?

    init(queue: DispatchQueue, now: @escaping () -> Date = Date.init,
         fetch: @escaping Fetch = { url, completion in
             let task = HermesSnapshotClient.fetch(from: url, completion: completion)
             return { task.cancel() }
         }, changed: @escaping () -> Void) {
        self.queue = queue
        self.now = now
        self.fetch = fetch
        self.changed = changed
    }

    func configure(_ next: URL?) {
        dispatchPrecondition(condition: .onQueue(queue))
        if next != endpoint {
            cancelPolling()
            endpoint = next
            state = next.map { HermesSnapshotState(endpoint: $0) }
            changed()
        }
        guard next != nil, timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .seconds(5), repeating: .seconds(5), leeway: .seconds(1))
        timer.setEventHandler { [weak self] in self?.poll() }
        self.timer = timer
        timer.resume()
        poll()
    }

    func pause() {
        dispatchPrecondition(condition: .onQueue(queue))
        guard timer != nil else { return }
        cancelPolling()
        state?.suspend()
        changed()
    }

    private func cancelPolling() {
        generation += 1
        timer?.cancel()
        timer = nil
        cancelRequest?()
        cancelRequest = nil
    }

    private func poll() {
        guard let endpoint, timer != nil, cancelRequest == nil else { return }
        let generation = generation
        cancelRequest = fetch(endpoint) { [weak self] reading in
            self?.queue.async { [weak self] in
                guard let self, self.generation == generation else { return }
                self.cancelRequest = nil
                let previous = self.state
                self.state?.receive(reading, now: self.now())
                if self.state != previous { self.changed() }
            }
        }
    }
}
