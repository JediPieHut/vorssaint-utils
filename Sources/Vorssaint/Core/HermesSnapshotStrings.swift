// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

struct HermesSnapshotStrings {
    let url: String
    let urlHelp: String
    let unavailable: String
    let waiting: String

    init(_ url: String, _ urlHelp: String, _ unavailable: String, _ waiting: String) {
        self.url = url
        self.urlHelp = urlHelp
        self.unavailable = unavailable
        self.waiting = waiting
    }
}

extension FeatureStrings {
    static func hermesSnapshot(_ language: AppLanguage) -> HermesSnapshotStrings {
        switch language {
        case .enUS: return .init("Snapshot URL", "Use an HTTPS URL without credentials or query parameters.", "Snapshot unavailable", "Waiting")
        case .nl: return .init("Snapshot-URL", "Gebruik een HTTPS-URL zonder inloggegevens of queryparameters.", "Snapshot niet beschikbaar", "Wacht")
        case .ptBR: return .init("URL do snapshot", "Use uma URL HTTPS sem credenciais nem parâmetros de consulta.", "Snapshot indisponível", "Aguardando")
        case .tr: return .init("Anlık görüntü adresi", "Kimlik bilgisi veya sorgu parametresi içermeyen bir HTTPS adresi kullanın.", "Anlık görüntü alınamadı", "Bekliyor")
        case .ru: return .init("URL снимка", "Используйте HTTPS-адрес без учётных данных и параметров запроса.", "Снимок недоступен", "Ожидание")
        case .es: return .init("URL de la instantánea", "Usa una URL HTTPS sin credenciales ni parámetros de consulta.", "Instantánea no disponible", "En espera")
        case .sk: return .init("URL snímky", "Použite HTTPS URL bez prihlasovacích údajov a parametrov dopytu.", "Snímka je nedostupná", "Čaká")
        case .cs: return .init("URL snímku", "Použijte HTTPS URL bez přihlašovacích údajů a parametrů dotazu.", "Snímek není dostupný", "Čeká")
        case .de: return .init("Snapshot-URL", "Verwende eine HTTPS-URL ohne Anmeldedaten oder Abfrageparameter.", "Snapshot nicht verfügbar", "Wartet")
        case .fr: return .init("URL de l’instantané", "Utilisez une URL HTTPS sans identifiants ni paramètres de requête.", "Instantané indisponible", "En attente")
        case .it: return .init("URL dello snapshot", "Usa un URL HTTPS senza credenziali né parametri di query.", "Snapshot non disponibile", "In attesa")
        case .ja: return .init("スナップショットのURL", "認証情報やクエリパラメータを含まないHTTPS URLを使用してください。", "スナップショットを取得できません", "待機中")
        case .ko: return .init("스냅샷 URL", "인증 정보나 쿼리 매개변수가 없는 HTTPS URL을 사용하세요.", "스냅샷을 가져올 수 없음", "대기 중")
        case .uk: return .init("URL знімка", "Використовуйте HTTPS-адресу без облікових даних і параметрів запиту.", "Знімок недоступний", "Очікування")
        case .zhHans: return .init("快照网址", "请使用不含凭据或查询参数的 HTTPS 网址。", "无法获取快照", "等待中")
        case .zhTW: return .init("快照網址", "請使用不含憑證或查詢參數的 HTTPS 網址。", "無法取得快照", "等待中")
        case .zhHK: return .init("快照網址", "請使用不含登入資料或查詢參數的 HTTPS 網址。", "無法取得快照", "等待中")
        case .ca: return .init("URL de la instantània", "Fes servir un URL HTTPS sense credencials ni paràmetres de consulta.", "Instantània no disponible", "En espera")
        }
    }
}
