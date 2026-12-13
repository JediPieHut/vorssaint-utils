// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

struct HermesSnapshotStrings {
    let title = "Hermes"
    let url: String
    let urlHelp: String
    let unavailable: String
    let waiting: String
    let partialHistory: String
    let activeSubagents: String

    init(_ url: String, _ urlHelp: String, _ unavailable: String, _ waiting: String,
         _ partialHistory: String, _ activeSubagents: String) {
        self.url = url
        self.urlHelp = urlHelp
        self.unavailable = unavailable
        self.waiting = waiting
        self.partialHistory = partialHistory
        self.activeSubagents = activeSubagents
    }
}

/// English fallback for the new tabs; German is shipped alongside it.
struct HermesIslandStrings {
    let language: AppLanguage
    private func pick(_ en: String, _ de: String) -> String { language == .de ? de : en }
    var overview: String { pick("Overview", "Übersicht") }
    var sessions: String { pick("Sessions", "Sitzungen") }
    var inbox: String { pick("Inbox", "Posteingang") }
    var back: String { pick("Back to sessions", "Zurück zu den Sitzungen") }
    var active: String { pick("Active", "Aktiv") }
    var recent: String { pick("Recent", "Zuletzt aktiv") }
    var subagents: String { pick("Subagents", "Subagenten") }
    var parent: String { pick("Parent conversation", "Übergeordnete Sitzung") }
    var untitled: String { pick("Untitled conversation", "Sitzung ohne Titel") }
    var noSessions: String { pick("No Hermes conversations yet.", "Noch keine Hermes-Sitzungen.") }
    var missing: String { pick("This conversation is no longer in the snapshot.", "Diese Sitzung ist nicht mehr im Snapshot.") }
    var running: String { pick("Running", "Läuft") }
    var idle: String { pick("Idle", "Inaktiv") }
    var completed: String { pick("Completed", "Abgeschlossen") }
    var input: String { pick("Input", "Eingabe") }
    var output: String { pick("Output", "Ausgabe") }
    var cacheRead: String { pick("Cache read", "Aus dem Cache") }
    var cacheWrite: String { pick("Cache write", "In den Cache") }
    var pending: String { pick("Waiting for you", "Wartet auf dich") }
    var noPending: String { pick("Nothing is waiting for you.", "Gerade wartet nichts auf dich.") }
    var approval: String { pick("Approval requested", "Freigabe erforderlich") }
    var clarification: String { pick("Question", "Rückfrage") }
    var once: String { pick("Allow once", "Einmal erlauben") }
    var deny: String { pick("Deny", "Ablehnen") }
    var answer: String { pick("Answer", "Antworten") }
    var reply: String { pick("Quick reply", "Schnellantwort") }
    var steer: String { pick("Send guidance", "Anweisung senden") }
    var send: String { pick("Send", "Senden") }
    var sent: String { pick("Response confirmed.", "Antwort bestätigt.") }
    var unconfirmed: String { pick("Hermes didn’t confirm the response. Check the original conversation before sending again.", "Hermes hat die Antwort nicht bestätigt. Prüfe die ursprüngliche Sitzung, bevor du erneut sendest.") }
    var fallback: String { pick("Respond in the original Hermes conversation.", "Antworte in der ursprünglichen Hermes-Sitzung.") }
    var readOnly: String { pick("Read-only. Enable Hermes controls in Settings to respond here.", "Nur Lesen. Erlaube Antworten in den Hermes-Einstellungen, um hier zu antworten.") }
    var unavailable: String { pick("Inbox unavailable. Check the connection and the Keychain token.", "Posteingang nicht verfügbar. Prüfe die Verbindung und den Token im Schlüsselbund.") }
    var controls: String { pick("Respond to Hermes from the island", "Aus der Insel an Hermes antworten") }
    var controlsHelp: String { pick("Approvals, answers and replies require a Keychain token for this server.", "Freigaben und Antworten erfordern einen Token für diesen Server im Schlüsselbund.") }
}

extension FeatureStrings {
    static func hermesIsland(_ language: AppLanguage) -> HermesIslandStrings { .init(language: language) }
    static func hermesSnapshot(_ language: AppLanguage) -> HermesSnapshotStrings {
        switch language {
        case .enUS: return .init("Snapshot URL", "Use an HTTPS URL without credentials or query parameters.", "Snapshot unavailable", "Waiting", "Partial history", "Active Hermes subagents")
        case .nl: return .init("Snapshot-URL", "Gebruik een HTTPS-URL zonder inloggegevens of queryparameters.", "Snapshot niet beschikbaar", "Wacht", "Onvolledige geschiedenis", "Actieve Hermes-subagenten")
        case .ptBR: return .init("URL do snapshot", "Use uma URL HTTPS sem credenciais nem parâmetros de consulta.", "Snapshot indisponível", "Aguardando", "Histórico parcial", "Subagentes ativos do Hermes")
        case .tr: return .init("Anlık görüntü adresi", "Kimlik bilgisi veya sorgu parametresi içermeyen bir HTTPS adresi kullanın.", "Anlık görüntü alınamadı", "Bekliyor", "Eksik geçmiş", "Etkin Hermes alt ajanları")
        case .ru: return .init("URL снимка", "Используйте HTTPS-адрес без учётных данных и параметров запроса.", "Снимок недоступен", "Ожидание", "Неполная история", "Активные субагенты Hermes")
        case .es: return .init("URL de la instantánea", "Usa una URL HTTPS sin credenciales ni parámetros de consulta.", "Instantánea no disponible", "En espera", "Historial parcial", "Subagentes activos de Hermes")
        case .sk: return .init("URL snímky", "Použite HTTPS URL bez prihlasovacích údajov a parametrov dopytu.", "Snímka je nedostupná", "Čaká", "Neúplná história", "Aktívni podagenti Hermes")
        case .cs: return .init("URL snímku", "Použijte HTTPS URL bez přihlašovacích údajů a parametrů dotazu.", "Snímek není dostupný", "Čeká", "Neúplná historie", "Aktivní podagenti Hermes")
        case .de: return .init("Snapshot-URL", "Verwende eine HTTPS-URL ohne Anmeldedaten oder Abfrageparameter.", "Snapshot nicht verfügbar", "Wartet", "Unvollständiger Verlauf", "Aktive Hermes-Subagenten")
        case .fr: return .init("URL de l’instantané", "Utilisez une URL HTTPS sans identifiants ni paramètres de requête.", "Instantané indisponible", "En attente", "Historique partiel", "Sous-agents Hermes actifs")
        case .it: return .init("URL dello snapshot", "Usa un URL HTTPS senza credenziali né parametri di query.", "Snapshot non disponibile", "In attesa", "Cronologia parziale", "Sottoagenti Hermes attivi")
        case .ja: return .init("スナップショットのURL", "認証情報やクエリパラメータを含まないHTTPS URLを使用してください。", "スナップショットを取得できません", "待機中", "一部の履歴のみ", "実行中のHermesサブエージェント")
        case .ko: return .init("스냅샷 URL", "인증 정보나 쿼리 매개변수가 없는 HTTPS URL을 사용하세요.", "스냅샷을 가져올 수 없음", "대기 중", "일부 기록만 표시", "실행 중인 Hermes 하위 에이전트")
        case .uk: return .init("URL знімка", "Використовуйте HTTPS-адресу без облікових даних і параметрів запиту.", "Знімок недоступний", "Очікування", "Неповна історія", "Активні субагенти Hermes")
        case .zhHans: return .init("快照网址", "请使用不含凭据或查询参数的 HTTPS 网址。", "无法获取快照", "等待中", "仅显示部分历史", "运行中的 Hermes 子代理")
        case .zhTW: return .init("快照網址", "請使用不含憑證或查詢參數的 HTTPS 網址。", "無法取得快照", "等待中", "僅顯示部分紀錄", "執行中的 Hermes 子代理")
        case .zhHK: return .init("快照網址", "請使用不含登入資料或查詢參數的 HTTPS 網址。", "無法取得快照", "等待中", "只顯示部分記錄", "執行中的 Hermes 子代理")
        case .ca: return .init("URL de la instantània", "Fes servir un URL HTTPS sense credencials ni paràmetres de consulta.", "Instantània no disponible", "En espera", "Historial parcial", "Subagents actius de Hermes")
        }
    }
}
