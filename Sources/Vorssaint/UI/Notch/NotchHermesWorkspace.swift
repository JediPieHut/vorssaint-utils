// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The authenticated channel only lives while the person has the AI page open.
@MainActor
private final class NotchHermesInbox: ObservableObject {
    enum Outcome: Equatable { case confirmed, unconfirmed }
    @Published private(set) var inbox: HermesControl.Inbox?
    @Published private(set) var checking = false
    @Published private(set) var sending = false
    @Published private(set) var outcome: Outcome?
    @Published private(set) var answered: [HermesControl.Pending.ID: Outcome] = [:]
    private var origin: URL?
    private var generation = UUID()
    private var sendTask: Task<Void, Never>?
    private var received: TimeInterval = 0

    func reading(for origin: URL?) -> HermesControl.Inbox? {
        origin != nil && origin == self.origin ? inbox : nil
    }

    func stop() {
        generation = UUID()
        origin = nil
        sendTask?.cancel()
        sendTask = nil
        inbox = nil
        checking = false
        sending = false
        outcome = nil
        answered = [:]
    }

    func poll(endpoint: URL, origin: URL?) async {
        guard !Task.isCancelled else { return }
        stop()
        guard let origin else { return }
        self.origin = origin
        checking = true
        while !Task.isCancelled, self.origin == origin, Self.permitted(endpoint, origin: origin) {
            if !sending {
                let before = generation
                let token = await Self.readToken(origin)
                guard !Task.isCancelled, self.origin == origin, Self.permitted(endpoint, origin: origin) else { return }
                if before == generation {
                    var next: HermesControl.Inbox?
                    if let token { next = await HermesControl.fetchInbox(origin: origin, token: token) }
                    guard !Task.isCancelled, self.origin == origin, Self.permitted(endpoint, origin: origin) else { return }
                    if before == generation {
                        if let next {
                            let pending = Set(next.requests.map(\.id))
                            answered = answered.filter { pending.contains($0.key) }
                            received = ProcessInfo.processInfo.systemUptime
                        }
                        inbox = next
                        checking = false
                    }
                }
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    @discardableResult
    func submit(endpoint: URL, origin: URL?, answer: String, pending: HermesControl.Pending? = nil,
                message: (session: String, kind: HermesControl.Kind)? = nil) -> Bool {
        guard let origin, Self.permitted(endpoint, origin: origin), !sending, let inbox = reading(for: origin),
              ProcessInfo.processInfo.systemUptime - received <= 15 else { return false }
        let response: HermesControl.Response?
        if let pending, answered[pending.id] == nil {
            response = inbox.response(to: pending, answer: answer)
        } else if let message {
            response = inbox.message(to: message.session, kind: message.kind, answer: answer)
        } else { return false }
        guard let response else { return false }
        generation = UUID() // An in-flight GET must not replace the result of this action.
        let attempt = generation
        outcome = nil
        sending = true
        sendTask = Task { [weak self] in
            let token = await Self.readToken(origin)
            guard let self, !Task.isCancelled, self.generation == attempt else { return }
            var confirmed = false
            if let token, Self.permitted(endpoint, origin: origin) {
                confirmed = await HermesControl.send(response, origin: origin, token: token)
            }
            guard !Task.isCancelled, self.generation == attempt else { return }
            let result: Outcome = confirmed ? .confirmed : .unconfirmed
            if let pending { self.answered[pending.id] = result }
            self.outcome = result
            self.sending = false
            self.sendTask = nil
        }
        return true
    }

    private static func permitted(_ endpoint: URL, origin: URL) -> Bool {
        let defaults = UserDefaults.standard
        let configured = NotchAgentSupport.hermesEndpoint(in: defaults)
        let consent = defaults.string(forKey: DefaultsKey.notchAgentsHermesControlOrigin) ?? ""
        return endpoint == configured && HermesControl.optedInOrigin(snapshot: configured, consent: consent) == origin
    }

    private nonisolated static func readToken(_ origin: URL) async -> String? {
        await Task.detached(priority: .utility) { HermesControlKeychain.token(for: origin) }.value
    }
}

@MainActor
struct NotchHermesWorkspace<Overview: View>: View {
    private enum Page: CaseIterable { case overview, sessions, inbox }
    private enum Composer: Equatable {
        case pending(HermesControl.Pending)
        case message(String, HermesControl.Kind)
    }

    let service: NotchService
    let endpoint: URL
    let snapshot: AgentUsageSnapshot
    let size: CGSize
    let overview: (CGFloat) -> Overview
    @StateObject private var control = NotchHermesInbox()
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.locale) private var locale
    @AppStorage(DefaultsKey.notchAgentsHermesControlOrigin) private var consent = ""
    @State private var page: Page = .overview
    @State private var detailID: String?
    @State private var composer: Composer?
    @State private var answer = ""
    @FocusState private var typing: Bool

    private var text: HermesIslandStrings { FeatureStrings.hermesIsland(l10n.language) }
    private var labels: HermesSnapshotStrings { FeatureStrings.hermesSnapshot(l10n.language) }
    private var origin: URL? { HermesControl.optedInOrigin(snapshot: endpoint, consent: consent) }
    private var matchesSnapshot: Bool { endpoint == snapshot.hermesEndpoint }
    private var sessions: HermesConversations { matchesSnapshot ? snapshot.hermesSessions : HermesConversations() }
    private var inbox: HermesControl.Inbox? { control.reading(for: origin) }
    private var requests: [HermesControl.Pending] {
        (inbox?.requests ?? []).filter { control.answered[$0.id] != .confirmed }
    }
    private var snapshotWaits: [HermesSnapshot.Session] {
        let covered = Set((inbox?.requests ?? []).map(\.sessionID))
        return sessions.waiting.filter { !covered.contains($0.id) }
    }
    private var badge: Int { requests.count + snapshotWaits.count }
    private var tint: Color { AgentProvider.hermes.tint }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 4) {
                ForEach(Page.allCases, id: \.self) { item in
                    Button { switchPage(item) } label: {
                        HStack(spacing: 4) {
                            Text(title(item)).lineLimit(1).minimumScaleFactor(0.75)
                            if item == .inbox, badge > 0 {
                                Text(badge.formatted(.number.locale(locale)))
                                    .font(.system(size: 9, weight: .semibold)).monospacedDigit()
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .foregroundStyle(.orange).background(.orange.opacity(0.17), in: Capsule())
                            }
                        }
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 8).frame(height: 23)
                        .foregroundStyle(.white.opacity(item == page ? 0.96 : 0.65))
                        .background(.white.opacity(item == page ? 0.13 : 0.04), in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(NotchButtonStyle(cornerRadius: 12))
                    .accessibilityAddTraits(item == page ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            if page == .overview {
                overview(max(0, size.height - 28))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        if control.sending { ProgressView().controlSize(.mini) }
                        if origin != nil, let outcome = control.outcome {
                            caption(outcome == .confirmed ? text.sent : text.unconfirmed)
                        }
                        switch page {
                        case .overview: EmptyView()
                        case .sessions: sessionContent
                        case .inbox: inboxContent
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(detailID)
                .scrollIndicators(.automatic)
            }
        }
        .task(id: origin) { await control.poll(endpoint: endpoint, origin: origin) }
        .onChange(of: origin) { _, _ in closeComposer() }
        .onChange(of: inbox) { _, _ in
            if case .pending(let pending) = composer,
               inbox?.requests.contains(pending) != true || inbox?.allows(.clarify) != true { closeComposer() }
            if case .message(_, let kind) = composer, inbox?.allows(kind) != true { closeComposer() }
        }
        .onChange(of: sessions.isCurrent) { _, isCurrent in
            if !isCurrent, case .message = composer { closeComposer() }
        }
        .onDisappear {
            control.stop()
            service.setPageLayer(.agents, close: nil)
        }
    }

    @ViewBuilder private var sessionContent: some View {
        if let detailID {
            Button(text.back) { closeDetail() }
                .buttonStyle(.bordered).controlSize(.small)
            if let row = sessions.session(detailID) { detail(row) } else { caption(text.missing) }
        } else {
            if !sessions.isCurrent {
                if !matchesSnapshot || snapshot.hermesStatus == .checking {
                    caption(FeatureStrings.notchAgents(l10n.language).loading)
                } else { caption(labels.unavailable) }
            }
            if !sessions.active.isEmpty {
                heading(text.active)
                ForEach(sessions.active) { sessionLink($0) }
            }
            if !sessions.recent.isEmpty {
                heading(text.recent)
                if matchesSnapshot && snapshot.hermesHistoryPartial { caption(labels.partialHistory) }
                ForEach(sessions.recent) { sessionLink($0) }
            } else if sessions.isCurrent && sessions.active.isEmpty { caption(text.noSessions) }
        }
    }

    private func sessionLink(_ row: HermesSnapshot.Session) -> some View {
        Button { showSession(row.id) } label: {
            NotchAgentCardChrome {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name(row)).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        caption([row.project, row.model, status(row)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    }
                    Spacer(minLength: 4)
                    Text(AgentFormat.tokens(row.tokens.total)).font(.caption.monospacedDigit()).foregroundStyle(tint)
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(NotchButtonStyle(cornerRadius: 10))
    }

    @ViewBuilder private func detail(_ row: HermesSnapshot.Session) -> some View {
        NotchAgentCardChrome {
            VStack(alignment: .leading, spacing: 5) {
                Text(name(row)).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                caption([row.project, row.model, status(row)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                caption(row.updatedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute().locale(locale)))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), alignment: .leading)], alignment: .leading, spacing: 6) {
                    tokens(text.input, row.inputTokens)
                    tokens(text.output, row.outputTokens)
                    tokens(text.cacheRead, row.cacheReadTokens)
                    tokens(text.cacheWrite, row.cacheWriteTokens)
                }
                if sessions.isCurrent, inbox?.allows(.reply) == true || (row.status == .running && inbox?.allows(.steer) == true) {
                    HStack {
                        if inbox?.allows(.reply) == true { action(text.reply) { begin(.message(row.id, .reply)) } }
                        if row.status == .running && inbox?.allows(.steer) == true { action(text.steer) { begin(.message(row.id, .steer)) } }
                    }
                    if case .message(let id, let kind) = composer, id == row.id {
                        let eligible = (kind != .steer || row.status == .running)
                            && inbox?.message(to: id, kind: kind, answer: answer) != nil
                        compose(kind == .reply ? text.reply : text.steer, canSend: eligible) {
                            guard kind != .steer || row.status == .running else { return false }
                            return control.submit(endpoint: endpoint, origin: origin, answer: answer, message: (id, kind))
                        }
                    }
                } else if sessions.isCurrent { caption(text.fallback) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let parent = row.parentId.flatMap(sessions.session) {
            heading(text.parent)
            sessionLink(parent)
        }
        let children = sessions.children(of: row.id)
        if !children.isEmpty {
            heading(text.subagents)
            ForEach(children) { sessionLink($0) }
        }
    }

    @ViewBuilder private var inboxContent: some View {
        if !requests.isEmpty || !snapshotWaits.isEmpty { heading(text.pending) }
        ForEach(requests) { pending in requestCard(pending) }
        ForEach(snapshotWaits) { row in sessionLink(row) }
        if origin == nil {
            caption(text.readOnly)
            if matchesSnapshot, case .unavailable = snapshot.hermesStatus { caption(labels.unavailable) }
        } else if control.checking { caption(FeatureStrings.notchAgents(l10n.language).loading) }
        else if inbox == nil { caption(text.unavailable) }
        if !snapshotWaits.isEmpty { caption(text.fallback) }
        if badge == 0 && (inbox != nil || (origin == nil && sessions.isCurrent)) { caption(text.noPending) }
    }

    private func requestCard(_ pending: HermesControl.Pending) -> some View {
        NotchAgentCardChrome {
            VStack(alignment: .leading, spacing: 6) {
                Label(pending.kind == .approval ? text.approval : text.clarification, systemImage: "exclamationmark.bubble")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange)
                if let row = sessions.session(pending.sessionID) {
                    Button(name(row)) { showSession(row.id) }.buttonStyle(.link)
                }
                Text(pending.text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                if control.answered[pending.id] == .unconfirmed || inbox?.allows(pending.kind) != true {
                    caption(text.fallback)
                } else if pending.kind == .approval {
                    HStack {
                        action(text.once) { control.submit(endpoint: endpoint, origin: origin, answer: "once", pending: pending) }
                        action(text.deny) { control.submit(endpoint: endpoint, origin: origin, answer: "deny", pending: pending) }
                    }
                } else if !pending.choices.isEmpty {
                    ForEach(pending.choices.indices, id: \.self) { index in
                        let choice = pending.choices[index]
                        action(choice) { control.submit(endpoint: endpoint, origin: origin, answer: choice, pending: pending) }
                            .disabled(inbox?.response(to: pending, answer: choice) == nil)
                    }
                } else if composer == .pending(pending) {
                    compose(text.answer, canSend: inbox?.response(to: pending, answer: answer) != nil) {
                        control.submit(endpoint: endpoint, origin: origin, answer: answer, pending: pending)
                    }
                } else {
                    action(text.answer) { begin(.pending(pending)) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func compose(_ title: String, canSend: Bool, submit: @escaping () -> Bool) -> some View {
        HStack(spacing: 5) {
            TextField(title, text: $answer, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...4).focused($typing)
                .onAppear { DispatchQueue.main.async { if composer != nil { typing = true } } }
            action(text.send) { if canSend, submit() { closeComposer() } }.disabled(!canSend)
            action(FeatureStrings.clipboard(l10n.language).cancel) { closeComposer() }
        }
    }

    private func action(_ label: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) { Text(label).lineLimit(3) }
            .buttonStyle(.bordered).controlSize(.small).disabled(control.sending)
    }

    private func heading(_ title: String) -> some View { Text(title).font(.caption.weight(.semibold)).accessibilityAddTraits(.isHeader) }
    private func caption(_ title: String) -> some View { Text(title).font(.caption).foregroundStyle(.secondary) }
    private func tokens(_ label: String, _ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            caption(label)
            Text(count.formatted(.number.locale(locale))).font(.caption.monospacedDigit()).foregroundStyle(tint)
        }
        .accessibilityElement(children: .combine)
    }

    private func title(_ item: Page) -> String {
        switch item {
        case .overview: return text.overview
        case .sessions: return text.sessions
        case .inbox: return text.inbox
        }
    }

    private func name(_ row: HermesSnapshot.Session) -> String {
        row.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? text.untitled : row.title
    }

    private func status(_ row: HermesSnapshot.Session) -> String? {
        switch row.status {
        case .running: return sessions.isCurrent ? text.running : nil
        case .waiting: return sessions.isCurrent ? labels.waiting : nil
        case .idle: return text.idle
        case .completed: return text.completed
        }
    }

    private func switchPage(_ next: Page) {
        guard next != page else { return }
        page = next
        closeDetail()
    }

    private func showSession(_ id: String) {
        closeComposer()
        page = .sessions
        detailID = id
        updateEscape()
    }

    private func closeDetail() {
        detailID = nil
        closeComposer()
    }

    private func begin(_ target: Composer) {
        service.focusAgentsComposer()
        answer = ""
        composer = target
        typing = true
        updateEscape()
    }

    private func closeComposer() {
        typing = false
        answer = ""
        composer = nil
        updateEscape()
    }

    private func updateEscape() {
        if composer != nil { service.setPageLayer(.agents) { closeComposer() } }
        else if detailID != nil { service.setPageLayer(.agents) { closeDetail() } }
        else { service.setPageLayer(.agents, close: nil) }
    }
}
