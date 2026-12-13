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

struct HermesIslandStrings {
    let overview: String
    let sessions: String
    let inbox: String
    let back: String
    let active: String
    let recent: String
    let subagents: String
    let parent: String
    let untitled: String
    let noSessions: String
    let missing: String
    let running: String
    let idle: String
    let completed: String
    let input: String
    let output: String
    let cacheRead: String
    let cacheWrite: String
    let pending: String
    let noPending: String
    let approval: String
    let clarification: String
    let once: String
    let deny: String
    let answer: String
    let reply: String
    let steer: String
    let send: String
    let sent: String
    let unconfirmed: String
    let fallback: String
    let readOnly: String
    let unavailable: String
    let controls: String
    let controlsHelp: String
}

extension FeatureStrings {
    static func hermesIsland(_ language: AppLanguage) -> HermesIslandStrings {
        switch language {
        case .enUS:
            return .init(overview: "Overview", sessions: "Sessions", inbox: "Inbox", back: "Back to sessions",
                         active: "Active", recent: "Recent", subagents: "Subagents", parent: "Parent conversation",
                         untitled: "Untitled conversation", noSessions: "No Hermes conversations yet.",
                         missing: "This conversation is no longer in the snapshot.",
                         running: "Running", idle: "Idle", completed: "Completed", input: "Input", output: "Output",
                         cacheRead: "Cache read", cacheWrite: "Cache write", pending: "Waiting for you", noPending: "Nothing is waiting for you.",
                         approval: "Approval requested", clarification: "Question", once: "Allow once", deny: "Deny",
                         answer: "Answer", reply: "Quick reply", steer: "Send guidance", send: "Send", sent: "Response confirmed.",
                         unconfirmed: "Hermes didn’t confirm the response. Check the original conversation before sending again.",
                         fallback: "Respond in the original Hermes conversation.", readOnly: "Read-only. Enable the paired Hermes inbox in Settings to see requests.",
                         unavailable: "Inbox unavailable. Check the connection and the Keychain token.",
                         controls: "Enable paired Hermes inbox", controlsHelp: "Requires a Keychain token for this server. Actions are available only if the server supports them.")
        case .nl:
            return .init(overview: "Overzicht", sessions: "Sessies", inbox: "Postvak in", back: "Terug naar sessies",
                         active: "Actief", recent: "Recent", subagents: "Subagenten", parent: "Bovenliggend gesprek",
                         untitled: "Naamloos gesprek", noSessions: "Nog geen Hermes-gesprekken.",
                         missing: "Dit gesprek staat niet meer in de momentopname.",
                         running: "Bezig", idle: "Inactief", completed: "Voltooid", input: "Invoer", output: "Uitvoer",
                         cacheRead: "Uit cache gelezen", cacheWrite: "Naar cache geschreven", pending: "Wacht op jou", noPending: "Er wacht niets op je.",
                         approval: "Goedkeuring gevraagd", clarification: "Vraag", once: "Eenmalig toestaan", deny: "Weigeren",
                         answer: "Beantwoorden", reply: "Snel antwoorden", steer: "Instructies sturen", send: "Versturen", sent: "Antwoord bevestigd.",
                         unconfirmed: "Hermes heeft het antwoord niet bevestigd. Controleer het oorspronkelijke gesprek voordat je opnieuw verstuurt.",
                         fallback: "Antwoord in het oorspronkelijke Hermes-gesprek.", readOnly: "Alleen-lezen. Schakel het gekoppelde Hermes-postvak in bij Instellingen om verzoeken te bekijken.",
                         unavailable: "Postvak niet beschikbaar. Controleer de verbinding en het token in Sleutelhanger.",
                         controls: "Gekoppeld Hermes-postvak inschakelen", controlsHelp: "Voor deze server is een token in Sleutelhanger nodig. Alleen acties die de server ondersteunt, zijn beschikbaar.")
        case .ptBR:
            return .init(overview: "Visão geral", sessions: "Sessões", inbox: "Caixa de entrada", back: "Voltar às sessões",
                         active: "Ativas", recent: "Recentes", subagents: "Subagentes", parent: "Conversa principal",
                         untitled: "Conversa sem título", noSessions: "Ainda não há conversas do Hermes.",
                         missing: "Esta conversa não está mais no snapshot.",
                         running: "Em execução", idle: "Inativa", completed: "Concluída", input: "Entrada", output: "Saída",
                         cacheRead: "Leitura do cache", cacheWrite: "Gravação no cache", pending: "Aguardando você", noPending: "Nada aguarda sua resposta.",
                         approval: "Aprovação solicitada", clarification: "Pergunta", once: "Permitir uma vez", deny: "Negar",
                         answer: "Responder", reply: "Resposta rápida", steer: "Enviar instruções", send: "Enviar", sent: "Resposta confirmada.",
                         unconfirmed: "O Hermes não confirmou a resposta. Confira a conversa original antes de enviar novamente.",
                         fallback: "Responda na conversa original do Hermes.", readOnly: "Somente leitura. Ative a caixa de entrada vinculada do Hermes nos Ajustes para ver as solicitações.",
                         unavailable: "Caixa de entrada indisponível. Verifique a conexão e o token nas Chaves.",
                         controls: "Ativar caixa de entrada vinculada do Hermes", controlsHelp: "É preciso ter um token nas Chaves para este servidor. Só ficam disponíveis as ações compatíveis com o servidor.")
        case .tr:
            return .init(overview: "Genel bakış", sessions: "Oturumlar", inbox: "Gelen kutusu", back: "Oturumlara dön",
                         active: "Etkin", recent: "Son kullanılanlar", subagents: "Alt ajanlar", parent: "Üst konuşma",
                         untitled: "Başlıksız konuşma", noSessions: "Henüz Hermes konuşması yok.",
                         missing: "Bu konuşma artık anlık görüntüde yer almıyor.",
                         running: "Çalışıyor", idle: "Boşta", completed: "Tamamlandı", input: "Girdi", output: "Çıktı",
                         cacheRead: "Önbellekten okuma", cacheWrite: "Önbelleğe yazma", pending: "Yanıtınız bekleniyor", noPending: "Yanıtınızı bekleyen bir istek yok.",
                         approval: "Onay istendi", clarification: "Soru", once: "Bir kez izin ver", deny: "Reddet",
                         answer: "Yanıtla", reply: "Hızlı yanıt", steer: "Yönerge gönder", send: "Gönder", sent: "Yanıt onaylandı.",
                         unconfirmed: "Hermes yanıtı onaylamadı. Yeniden göndermeden önce asıl konuşmayı kontrol edin.",
                         fallback: "Asıl Hermes konuşmasında yanıtlayın.", readOnly: "Salt okunur. İstekleri görmek için Ayarlar’da eşleştirilmiş Hermes gelen kutusunu açın.",
                         unavailable: "Gelen kutusuna erişilemiyor. Bağlantıyı ve Anahtar Zinciri’ndeki erişim belirtecini kontrol edin.",
                         controls: "Eşleştirilmiş Hermes gelen kutusunu aç", controlsHelp: "Bu sunucu için Anahtar Zinciri’nde bir erişim belirteci gerekir. Yalnızca sunucunun desteklediği işlemler kullanılabilir.")
        case .ru:
            return .init(overview: "Обзор", sessions: "Сеансы", inbox: "Входящие", back: "К списку сеансов",
                         active: "Активные", recent: "Недавние", subagents: "Подагенты", parent: "Родительский диалог",
                         untitled: "Диалог без названия", noSessions: "Диалогов Hermes пока нет.",
                         missing: "Этого диалога больше нет в снимке.",
                         running: "Выполняется", idle: "Бездействует", completed: "Завершено", input: "Ввод", output: "Вывод",
                         cacheRead: "Чтение из кеша", cacheWrite: "Запись в кеш", pending: "Ждут вашего ответа", noPending: "Ничего не ждёт вашего ответа.",
                         approval: "Запрошено разрешение", clarification: "Вопрос", once: "Разрешить один раз", deny: "Отклонить",
                         answer: "Ответить", reply: "Быстрый ответ", steer: "Отправить указания", send: "Отправить", sent: "Ответ подтверждён.",
                         unconfirmed: "Hermes не подтвердил ответ. Прежде чем отправить его снова, проверьте исходный диалог.",
                         fallback: "Ответьте в исходном диалоге Hermes.", readOnly: "Только чтение. Чтобы видеть запросы, включите привязанные входящие Hermes в настройках.",
                         unavailable: "Входящие недоступны. Проверьте подключение и токен в Связке ключей.",
                         controls: "Включить привязанные входящие Hermes", controlsHelp: "Для этого сервера нужен токен в Связке ключей. Доступны только действия, которые поддерживает сервер.")
        case .es:
            return .init(overview: "Resumen", sessions: "Sesiones", inbox: "Bandeja de entrada", back: "Volver a las sesiones",
                         active: "Activas", recent: "Recientes", subagents: "Subagentes", parent: "Conversación principal",
                         untitled: "Conversación sin título", noSessions: "Aún no hay conversaciones de Hermes.",
                         missing: "Esta conversación ya no está en la instantánea.",
                         running: "En curso", idle: "Inactiva", completed: "Completada", input: "Entrada", output: "Salida",
                         cacheRead: "Lectura de caché", cacheWrite: "Escritura en caché", pending: "Pendientes de tu respuesta", noPending: "No hay nada pendiente de tu respuesta.",
                         approval: "Se solicita aprobación", clarification: "Pregunta", once: "Permitir una vez", deny: "Denegar",
                         answer: "Responder", reply: "Respuesta rápida", steer: "Enviar indicaciones", send: "Enviar", sent: "Respuesta confirmada.",
                         unconfirmed: "Hermes no ha confirmado la respuesta. Revisa la conversación original antes de volver a enviarla.",
                         fallback: "Responde en la conversación original de Hermes.", readOnly: "Solo lectura. Activa la bandeja vinculada de Hermes en Ajustes para ver las solicitudes.",
                         unavailable: "Bandeja no disponible. Comprueba la conexión y el token del llavero.",
                         controls: "Activar bandeja vinculada de Hermes", controlsHelp: "Este servidor requiere un token en el llavero. Solo están disponibles las acciones que admite el servidor.")
        case .sk:
            return .init(overview: "Prehľad", sessions: "Relácie", inbox: "Doručené", back: "Späť na relácie",
                         active: "Aktívne", recent: "Nedávne", subagents: "Podagenti", parent: "Nadradená konverzácia",
                         untitled: "Konverzácia bez názvu", noSessions: "Zatiaľ žiadne konverzácie Hermes.",
                         missing: "Táto konverzácia už nie je v snímke.",
                         running: "Prebieha", idle: "Nečinná", completed: "Dokončená", input: "Vstup", output: "Výstup",
                         cacheRead: "Čítanie z cache", cacheWrite: "Zápis do cache", pending: "Čaká na vašu odpoveď", noPending: "Nič nečaká na vašu odpoveď.",
                         approval: "Žiadosť o schválenie", clarification: "Otázka", once: "Povoliť raz", deny: "Zamietnuť",
                         answer: "Odpovedať", reply: "Rýchla odpoveď", steer: "Odoslať pokyny", send: "Odoslať", sent: "Odpoveď bola potvrdená.",
                         unconfirmed: "Hermes nepotvrdil odpoveď. Pred opätovným odoslaním skontrolujte pôvodnú konverzáciu.",
                         fallback: "Odpovedzte v pôvodnej konverzácii Hermes.", readOnly: "Len na čítanie. Ak chcete zobraziť žiadosti, zapnite v nastaveniach spárovanú schránku Hermes.",
                         unavailable: "Schránka nie je dostupná. Skontrolujte pripojenie a token v Kľúčenke.",
                         controls: "Zapnúť spárovanú schránku Hermes", controlsHelp: "Tento server vyžaduje token v Kľúčenke. Dostupné sú len akcie, ktoré server podporuje.")
        case .cs:
            return .init(overview: "Přehled", sessions: "Relace", inbox: "Doručené", back: "Zpět na relace",
                         active: "Aktivní", recent: "Nedávné", subagents: "Podagenti", parent: "Nadřazená konverzace",
                         untitled: "Konverzace bez názvu", noSessions: "Zatím žádné konverzace Hermes.",
                         missing: "Tato konverzace už není ve snímku.",
                         running: "Probíhá", idle: "Nečinná", completed: "Dokončená", input: "Vstup", output: "Výstup",
                         cacheRead: "Čtení z cache", cacheWrite: "Zápis do cache", pending: "Čeká na vaši odpověď", noPending: "Nic nečeká na vaši odpověď.",
                         approval: "Žádost o schválení", clarification: "Dotaz", once: "Povolit jednou", deny: "Zamítnout",
                         answer: "Odpovědět", reply: "Rychlá odpověď", steer: "Odeslat pokyny", send: "Odeslat", sent: "Odpověď byla potvrzena.",
                         unconfirmed: "Hermes odpověď nepotvrdil. Před opětovným odesláním zkontrolujte původní konverzaci.",
                         fallback: "Odpovězte v původní konverzaci Hermes.", readOnly: "Jen pro čtení. Chcete-li zobrazit žádosti, zapněte v nastavení spárovanou schránku Hermes.",
                         unavailable: "Schránka není dostupná. Zkontrolujte připojení a token v Klíčence.",
                         controls: "Zapnout spárovanou schránku Hermes", controlsHelp: "Tento server vyžaduje token v Klíčence. Dostupné jsou jen akce, které server podporuje.")
        case .de:
            return .init(overview: "Übersicht", sessions: "Sitzungen", inbox: "Posteingang", back: "Zurück zu den Sitzungen",
                         active: "Aktiv", recent: "Zuletzt aktiv", subagents: "Subagenten", parent: "Übergeordnete Sitzung",
                         untitled: "Sitzung ohne Titel", noSessions: "Noch keine Hermes-Sitzungen.",
                         missing: "Diese Sitzung ist nicht mehr im Snapshot.",
                         running: "Läuft", idle: "Inaktiv", completed: "Abgeschlossen", input: "Eingabe", output: "Ausgabe",
                         cacheRead: "Aus dem Cache", cacheWrite: "In den Cache", pending: "Wartet auf dich", noPending: "Gerade wartet nichts auf dich.",
                         approval: "Freigabe erforderlich", clarification: "Rückfrage", once: "Einmal erlauben", deny: "Ablehnen",
                         answer: "Antworten", reply: "Schnellantwort", steer: "Anweisung senden", send: "Senden", sent: "Antwort bestätigt.",
                         unconfirmed: "Hermes hat die Antwort nicht bestätigt. Prüfe die ursprüngliche Sitzung, bevor du erneut sendest.",
                         fallback: "Antworte in der ursprünglichen Hermes-Sitzung.", readOnly: "Nur Lesen. Aktiviere in den Einstellungen den gekoppelten Hermes-Posteingang, um Anfragen zu sehen.",
                         unavailable: "Posteingang nicht verfügbar. Prüfe die Verbindung und den Token im Schlüsselbund.",
                         controls: "Gekoppelten Hermes-Posteingang aktivieren", controlsHelp: "Für diesen Server ist ein Token im Schlüsselbund nötig. Nur vom Server unterstützte Aktionen sind verfügbar.")
        case .fr:
            return .init(overview: "Vue d’ensemble", sessions: "Sessions", inbox: "Boîte de réception", back: "Retour aux sessions",
                         active: "Actives", recent: "Récentes", subagents: "Sous-agents", parent: "Conversation parente",
                         untitled: "Conversation sans titre", noSessions: "Aucune conversation Hermes pour le moment.",
                         missing: "Cette conversation ne figure plus dans l’instantané.",
                         running: "En cours", idle: "Inactive", completed: "Terminée", input: "Entrée", output: "Sortie",
                         cacheRead: "Lecture du cache", cacheWrite: "Écriture dans le cache", pending: "En attente de votre réponse", noPending: "Aucune demande n’attend votre réponse.",
                         approval: "Autorisation demandée", clarification: "Question", once: "Autoriser une fois", deny: "Refuser",
                         answer: "Répondre", reply: "Réponse rapide", steer: "Envoyer des consignes", send: "Envoyer", sent: "Réponse confirmée.",
                         unconfirmed: "Hermes n’a pas confirmé la réponse. Vérifiez la conversation d’origine avant tout nouvel envoi.",
                         fallback: "Répondez dans la conversation Hermes d’origine.", readOnly: "Lecture seule. Activez la boîte Hermes jumelée dans les réglages pour voir les demandes.",
                         unavailable: "Boîte de réception indisponible. Vérifiez la connexion et le jeton dans le trousseau.",
                         controls: "Activer la boîte Hermes jumelée", controlsHelp: "Ce serveur nécessite un jeton dans le trousseau. Seules les actions prises en charge par le serveur sont disponibles.")
        case .it:
            return .init(overview: "Panoramica", sessions: "Sessioni", inbox: "Posta in arrivo", back: "Torna alle sessioni",
                         active: "Attive", recent: "Recenti", subagents: "Sottoagenti", parent: "Conversazione principale",
                         untitled: "Conversazione senza titolo", noSessions: "Non ci sono ancora conversazioni Hermes.",
                         missing: "Questa conversazione non è più nello snapshot.",
                         running: "In corso", idle: "Inattiva", completed: "Completata", input: "Input", output: "Output",
                         cacheRead: "Lettura dalla cache", cacheWrite: "Scrittura nella cache", pending: "In attesa di una risposta", noPending: "Non ci sono richieste a cui rispondere.",
                         approval: "Autorizzazione richiesta", clarification: "Domanda", once: "Consenti una volta", deny: "Nega",
                         answer: "Rispondi", reply: "Risposta rapida", steer: "Invia istruzioni", send: "Invia", sent: "Risposta confermata.",
                         unconfirmed: "Hermes non ha confermato la risposta. Controlla la conversazione originale prima di inviarla di nuovo.",
                         fallback: "Rispondi nella conversazione Hermes originale.", readOnly: "Sola lettura. Attiva la posta in arrivo abbinata di Hermes nelle impostazioni per vedere le richieste.",
                         unavailable: "Posta in arrivo non disponibile. Controlla la connessione e il token nel Portachiavi.",
                         controls: "Attiva la posta in arrivo abbinata di Hermes", controlsHelp: "Questo server richiede un token nel Portachiavi. Sono disponibili solo le azioni supportate dal server.")
        case .ja:
            return .init(overview: "概要", sessions: "セッション", inbox: "受信トレイ", back: "セッション一覧に戻る",
                         active: "進行中", recent: "最近のセッション", subagents: "サブエージェント", parent: "親の会話",
                         untitled: "タイトルのない会話", noSessions: "Hermes の会話はまだありません。",
                         missing: "この会話はスナップショットに含まれていません。",
                         running: "実行中", idle: "待機中", completed: "完了", input: "入力", output: "出力",
                         cacheRead: "キャッシュ読み込み", cacheWrite: "キャッシュ書き込み", pending: "対応待ち", noPending: "対応が必要なリクエストはありません。",
                         approval: "承認のリクエスト", clarification: "質問", once: "一度だけ許可", deny: "拒否",
                         answer: "回答する", reply: "クイック返信", steer: "指示を送る", send: "送信", sent: "応答が確認されました。",
                         unconfirmed: "Hermes が応答を確認できませんでした。再送する前に元の会話を確認してください。",
                         fallback: "元の Hermes の会話で応答してください。", readOnly: "読み取り専用です。リクエストを表示するには、設定でペアリング済みの Hermes 受信トレイを有効にしてください。",
                         unavailable: "受信トレイを利用できません。接続とキーチェーンのトークンを確認してください。",
                         controls: "ペアリング済みの Hermes 受信トレイを有効にする", controlsHelp: "このサーバー用のトークンがキーチェーンに必要です。サーバーが対応している操作のみ利用できます。")
        case .ko:
            return .init(overview: "개요", sessions: "세션", inbox: "받은 편지함", back: "세션 목록으로 돌아가기",
                         active: "진행 중인 세션", recent: "최근 세션", subagents: "하위 에이전트", parent: "상위 대화",
                         untitled: "제목 없는 대화", noSessions: "아직 Hermes 대화가 없습니다.",
                         missing: "이 대화는 더 이상 스냅샷에 없습니다.",
                         running: "실행 중", idle: "유휴", completed: "완료", input: "입력", output: "출력",
                         cacheRead: "캐시 읽기", cacheWrite: "캐시 쓰기", pending: "응답 대기 중", noPending: "응답을 기다리는 요청이 없습니다.",
                         approval: "승인 요청", clarification: "질문", once: "한 번 허용", deny: "거부",
                         answer: "답변", reply: "빠른 답장", steer: "지시 보내기", send: "보내기", sent: "응답이 확인되었습니다.",
                         unconfirmed: "Hermes가 응답을 확인하지 않았습니다. 다시 보내기 전에 원래 대화를 확인하세요.",
                         fallback: "원래 Hermes 대화에서 응답하세요.", readOnly: "읽기 전용입니다. 요청을 보려면 설정에서 연결된 Hermes 받은 편지함을 켜세요.",
                         unavailable: "받은 편지함을 사용할 수 없습니다. 연결과 키체인의 토큰을 확인하세요.",
                         controls: "연결된 Hermes 받은 편지함 켜기", controlsHelp: "이 서버에 대한 키체인 토큰이 필요합니다. 서버가 지원하는 작업만 사용할 수 있습니다.")
        case .uk:
            return .init(overview: "Огляд", sessions: "Сеанси", inbox: "Вхідні", back: "До списку сеансів",
                         active: "Активні", recent: "Нещодавні", subagents: "Субагенти", parent: "Батьківська розмова",
                         untitled: "Розмова без назви", noSessions: "Розмов Hermes ще немає.",
                         missing: "Цієї розмови більше немає в знімку.",
                         running: "Виконується", idle: "Бездіяльний", completed: "Завершено", input: "Вхідні дані", output: "Вихідні дані",
                         cacheRead: "Читання з кешу", cacheWrite: "Запис у кеш", pending: "Чекають на вашу відповідь", noPending: "Ніщо не чекає на вашу відповідь.",
                         approval: "Запит на дозвіл", clarification: "Запитання", once: "Дозволити один раз", deny: "Відхилити",
                         answer: "Відповісти", reply: "Швидка відповідь", steer: "Надіслати вказівки", send: "Надіслати", sent: "Відповідь підтверджено.",
                         unconfirmed: "Hermes не підтвердив відповідь. Перш ніж надіслати її знову, перевірте початкову розмову.",
                         fallback: "Відповідайте в початковій розмові Hermes.", readOnly: "Лише для читання. Щоб бачити запити, увімкніть у параметрах пов’язану скриньку Hermes.",
                         unavailable: "Скринька недоступна. Перевірте з’єднання й токен у В’язці ключів.",
                         controls: "Увімкнути пов’язану скриньку Hermes", controlsHelp: "Для цього сервера потрібен токен у В’язці ключів. Доступні лише дії, які підтримує сервер.")
        case .zhHans:
            return .init(overview: "概览", sessions: "会话", inbox: "收件箱", back: "返回会话列表",
                         active: "活跃", recent: "最近", subagents: "子代理", parent: "上级会话",
                         untitled: "未命名会话", noSessions: "还没有 Hermes 会话。",
                         missing: "此会话已不在快照中。",
                         running: "运行中", idle: "空闲", completed: "已完成", input: "输入", output: "输出",
                         cacheRead: "缓存读取", cacheWrite: "缓存写入", pending: "等待你处理", noPending: "没有待处理的请求。",
                         approval: "请求批准", clarification: "问题", once: "仅允许一次", deny: "拒绝",
                         answer: "回答", reply: "快速回复", steer: "发送指示", send: "发送", sent: "回复已确认。",
                         unconfirmed: "Hermes 未确认回复。请先查看原会话，再重新发送。",
                         fallback: "请在原 Hermes 会话中回复。", readOnly: "只读。请在设置中启用已配对的 Hermes 收件箱以查看请求。",
                         unavailable: "收件箱不可用。请检查连接和钥匙串中的令牌。",
                         controls: "启用已配对的 Hermes 收件箱", controlsHelp: "钥匙串中必须有此服务器的令牌。仅可使用服务器支持的操作。")
        case .zhTW:
            return .init(overview: "總覽", sessions: "對話", inbox: "收件匣", back: "返回對話列表",
                         active: "進行中", recent: "最近使用", subagents: "子代理程式", parent: "上層對話",
                         untitled: "未命名對話", noSessions: "尚無 Hermes 對話。",
                         missing: "此對話已不在快照中。",
                         running: "執行中", idle: "閒置", completed: "已完成", input: "輸入", output: "輸出",
                         cacheRead: "讀取快取", cacheWrite: "寫入快取", pending: "等候你處理", noPending: "沒有待處理的請求。",
                         approval: "請求核准", clarification: "問題", once: "僅允許一次", deny: "拒絕",
                         answer: "回答", reply: "快速回覆", steer: "傳送指示", send: "傳送", sent: "回覆已確認。",
                         unconfirmed: "Hermes 未確認回覆。請先查看原本的對話，再重新傳送。",
                         fallback: "請在原本的 Hermes 對話中回覆。", readOnly: "唯讀。請在設定中啟用已配對的 Hermes 收件匣，以查看請求。",
                         unavailable: "無法使用收件匣。請檢查連線與鑰匙圈中的權杖。",
                         controls: "啟用已配對的 Hermes 收件匣", controlsHelp: "鑰匙圈中必須有這部伺服器的權杖。只能使用伺服器支援的操作。")
        case .zhHK:
            return .init(overview: "概覽", sessions: "對話", inbox: "收件箱", back: "返回對話列表",
                         active: "進行中", recent: "最近使用", subagents: "子代理程式", parent: "上層對話",
                         untitled: "未命名對話", noSessions: "暫無 Hermes 對話。",
                         missing: "此對話已不在快照內。",
                         running: "執行中", idle: "閒置", completed: "已完成", input: "輸入", output: "輸出",
                         cacheRead: "讀取快取", cacheWrite: "寫入快取", pending: "等候你處理", noPending: "沒有待處理的要求。",
                         approval: "要求批准", clarification: "問題", once: "只允許一次", deny: "拒絕",
                         answer: "回答", reply: "快速回覆", steer: "傳送指示", send: "傳送", sent: "回覆已確認。",
                         unconfirmed: "Hermes 未有確認回覆。請先查看原有對話，再重新傳送。",
                         fallback: "請在原有的 Hermes 對話中回覆。", readOnly: "唯讀。請在設定中啟用已配對的 Hermes 收件箱，以查看要求。",
                         unavailable: "收件箱未能使用。請檢查連線及鑰匙圈內的權杖。",
                         controls: "啟用已配對的 Hermes 收件箱", controlsHelp: "鑰匙圈內必須有此伺服器的權杖。只可使用伺服器支援的操作。")
        case .ca:
            return .init(overview: "Vista general", sessions: "Sessions", inbox: "Safata d’entrada", back: "Torna a les sessions",
                         active: "Actives", recent: "Recents", subagents: "Subagents", parent: "Conversa principal",
                         untitled: "Conversa sense títol", noSessions: "Encara no hi ha converses d’Hermes.",
                         missing: "Aquesta conversa ja no és a la instantània.",
                         running: "En curs", idle: "Inactiva", completed: "Completada", input: "Entrada", output: "Sortida",
                         cacheRead: "Lectura de la memòria cau", cacheWrite: "Escriptura a la memòria cau", pending: "Esperen la teva resposta", noPending: "No hi ha cap petició pendent de resposta.",
                         approval: "Petició d’aprovació", clarification: "Pregunta", once: "Permet-ho una vegada", deny: "Denega",
                         answer: "Respon", reply: "Resposta ràpida", steer: "Envia instruccions", send: "Envia", sent: "Resposta confirmada.",
                         unconfirmed: "Hermes no ha confirmat la resposta. Revisa la conversa original abans de tornar-la a enviar.",
                         fallback: "Respon a la conversa original d’Hermes.", readOnly: "Només lectura. Activa la safata vinculada d’Hermes a la configuració per veure les peticions.",
                         unavailable: "Safata no disponible. Comprova la connexió i el testimoni al clauer.",
                         controls: "Activa la safata vinculada d’Hermes", controlsHelp: "Cal un testimoni al clauer per a aquest servidor. Només estan disponibles les accions que admet el servidor.")
        }
    }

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
