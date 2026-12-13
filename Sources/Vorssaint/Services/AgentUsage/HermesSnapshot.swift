// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct HermesSnapshot: Decodable, Equatable {
    enum Status: String, Decodable { case running, idle, completed, waiting }

    struct Session: Decodable, Equatable {
        let id: String
        let title: String
        let model: String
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

/// Each task owns a bounded buffer. The lock also covers registration before
/// a newly created task is resumed on URLSession's delegate queue.
final class HermesSnapshotClient: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private static let maximumBytes = 4 * 1024 * 1024
    private static let maximumSessions = 4_256
    private enum Failure: Error { case invalidSnapshot }
    private struct Download {
        let completion: @Sendable (HermesSnapshot?) -> Void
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
        let task = session.dataTask(with: request(for: url))
        delegate.lock.withLock { delegate.downloads[task.taskIdentifier] = Download(completion: completion) }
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
        let acceptable = (response as? HTTPURLResponse)?.statusCode == 200
            && response.expectedContentLength <= Self.maximumBytes
        completionHandler(acceptable ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        let accepted = lock.withLock {
            let id = dataTask.taskIdentifier
            guard downloads[id]?.overflow == false, let count = downloads[id]?.data.count else { return false }
            guard chunk.count <= Self.maximumBytes - count else {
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
        download.completion(error == nil && !download.overflow ? try? Self.decode(download.data, response: task.response) : nil)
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
    private var reading: HermesSnapshot?
    private(set) var connection: Connection = .checking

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
        result.hermesStatus = connection
        guard let reading else { return }
        result.hermesHistoryPartial = reading.historyPartial == true
        var unique: [String: HermesSnapshot.Session] = [:]
        for row in reading.sessions where row.updatedAt >= (unique[row.id]?.updatedAt ?? .distantPast) {
            unique[row.id] = row
        }
        let rows = unique.values.sorted { $0.id < $1.id }
        let now = result.now
        if case .current = connection, abs(now.timeIntervalSince(reading.generatedAt)) <= Self.freshness {
            let running = rows.filter { $0.status == .running }
            let grouped = Self.groupedChildren(in: running)
            result.hermesGroupedRunningCount = grouped.count
            result.live = (result.live + running.filter { !grouped.contains($0.id) }.map(\.live))
                .sorted { ($0.started, $0.id) < ($1.started, $1.id) }
            result.hermesWaiting = rows.filter { $0.status == .waiting }.map(\.live).sorted { $0.started < $1.started }
        } else if case .current = connection {
            result.hermesStatus = .unavailable(lastSnapshot: reading.generatedAt)
        }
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
            state = next == nil ? nil : HermesSnapshotState()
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
