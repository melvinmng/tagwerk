# OAuth-Anbindung von Google und Anthropic in Tagwerk (#336)

Stand: 02.12.2026. Gehört zu Issue [#336](https://github.com/melvinmng/tagwerk/issues/336) „Prüfen, ob auch Google oder Anthropic per OAuth in Tagwerk eingebunden werden können“. Reine Recherche: Es wurde kein Code geändert. Alle Webquellen wurden am 02.12.2026 abgerufen.

Kennzeichnung der Aussagen in diesem Dokument:

- **[V]** verifiziert: im Wortlaut oder inhaltlich aus der genannten Primärquelle (offizielle Dokumentation, Bedingungen, Richtlinien) entnommen.
- **[S]** Sekundärquelle: Blog, Forum, Presse oder GitHub-Diskussion. Nicht als gesichert zu behandeln.
- **[A]** Annahme oder eigene Schlussfolgerung aus verifizierten Aussagen. Nicht belegt.
- Zitate aus Webseiten, die nicht per `curl` im Wortlaut geprüft wurden, sind sinngemäß wiedergegeben und so gekennzeichnet. Wörtlich geprüft (Zeichen für Zeichen aus dem Seitenquelltext) sind nur die in Abschnitt 4 und 5 ausdrücklich als „wörtlich“ markierten Stellen.

## 1. Ergebnis in Kürze

1. **Anthropic: Ein „Mit Claude anmelden“, das das Pro- oder Max-Abo des Nutzers verwendet, ist für Dritte nicht erlaubt.** Die Rechts- und Compliance-Seite von Claude Code sagt wörtlich, Anthropic erlaube Drittentwicklern nicht, „Claude.ai login into their own applications“ anzubieten oder Anfragen über Free-, Pro-, Max- oder Ultra-Zugangsdaten zu leiten; Entwickler sollen API-Key-Authentifizierung nutzen [V]. Die Nutzungsrichtlinie (gültig ab 12.11.2026) verbietet wörtlich, Zugriff auf Claude „through unauthorized means, including services that route requests through consumer subscriptions“ weiterzugeben [V]. Ein dokumentiertes Freigabeverfahren für Dritte, das diese Sperre aufhebt, wurde nicht gefunden [V, Negativbefund]. Technisch lassen sich die Claude-Code-Token nachbauen (Community-Projekte [S]), das wäre aber ein Verstoß mit Sperrrisiko.
2. **Anthropic hat seit dem 17.11.2026 einen offiziellen OAuth-Weg für Dritte: „Linked billing“ (Beta). Er passt nicht zu Tagwerk.** Der Kunde verknüpft seine eigene Claude-Console-Organisation, **bezahlt wird per API-Preis, nicht über das Abo**; Organisationen mit nur einem Abo können nicht verknüpfen. Der Dienst braucht einen **eigenen Server** (Client-Authentifizierung per Identity-Provider-Token, kein Client-Secret), und eine App kann **nicht mit der Console-Organisation verknüpft werden, die sie besitzt**. Für eine Einzelnutzer-App ohne Server ist das nicht umsetzbar [V].
3. **Anthropic: Der legitime Weg zum „Abo-Kontingent“ sind die monatlichen API-Guthaben, nicht OAuth.** Max (100 US-Dollar), Ultra (200 US-Dollar) und Team bekommen monatliche API-Guthaben, die mit einem API-Key der verknüpften Console-Organisation nutzbar sind; **Pro ist ausgeschlossen** [V]. Tagwerk bräuchte dafür nur einen vom Nutzer eingegebenen API-Key (Schlüsselbund).
4. **Google: Das Gemini-Abo (Google AI Pro/Ultra) lässt sich nicht über OAuth für Tagwerk nutzen.** Laut Google gilt das Tageskontingent des Abos „only within the Google AI Studio web interface“; für API-Aufrufe gilt separate API-Abrechnung [V]. Die Gemini-CLI-Anmeldung („Login with Google“) mit Fremdsoftware zu nutzen, nennt Google ausdrücklich einen Verstoß, der zur Sperre des Kontos führen kann [V]; Sperrungen sind dokumentiert [V für die Ankündigung, S für Einzelberichte].
5. **Google bietet offiziell OAuth für die Gemini API (Generative Language API).** Technisch ist es auf iOS machbar, bringt für eine Einzelnutzer-App aber **keinen Vorteil gegenüber einem API-Key**: gleiche Abrechnung über ein Cloud-Projekt [A], im Test-Modus verfällt das Refresh-Token nach 7 Tagen [V], und die Google-Dokumentation nennt das Verfahren eine vereinfachte Testumgebung [V].
6. **Empfehlung:** Keinen OAuth-Weg für Google oder Anthropic bauen. Falls ein zweiter Anbieter gewünscht ist (Ausfallschutz für die ChatGPT-Vorschau, siehe Entwurf §7), dann **Claude per API-Key** (im Entwurf bereits vorgesehen, aber nie gebaut [V, Repo]) und optional Gemini per API-Key im **bezahlten** Tarif, weil der kostenlose Tarif die Eingaben zur Produktverbesserung nutzt [V]. Vorher ist eine Anbieter-Abstraktion in `AIKit` nötig (Abschnitt 8).
7. **Nicht verifiziert** (Abschnitt 9): ob die Scopes der Gemini API als „sensitive“ oder „restricted“ eingestuft sind; ob eine private, unveröffentlichte App im Status „In production“ ohne Verifizierung langlebige Refresh-Token bekommt; ob App Attest mit der kostenlosen Personal Team funktioniert; ob Claude und Gemini ein gemeinsames Chat-Completions-Format erlauben; Einzelheiten zu Sperrungen (nur Berichte).

## 2. Fragestellung

Tagwerk meldet den Nutzer heute mit **„Sign in with ChatGPT“** an und nutzt dessen ChatGPT-Abo für Planung, Assistent, Notizen und Rezepte. Issue #336 fragt, ob sich ebenso **Google (Gemini)** oder **Anthropic (Claude)** per OAuth einbinden lassen, also ohne dass der Nutzer einen API-Key anlegt und ohne Abrechnung pro Token.

Zu klären war je Anbieter:

- Gibt es einen **offiziellen** OAuth-Weg für Dritt-Apps, und zählt der Verbrauch gegen das **Abo** des Nutzers oder gegen eine **API-Abrechnung**?
- Was sagen **Bedingungen und Richtlinien** zur Nutzung von Abo-Token in Fremdsoftware, und wie hoch ist das **Sperrrisiko**?
- Ist es auf **iOS** machbar (`ASWebAuthenticationSession`, PKCE, Token-Erneuerung)?
- Was kostet es den Nutzer, und wie groß ist der Aufwand in der bestehenden KI-Schicht?

Die Alternative ist jeweils ein **vom Nutzer eingegebener API-Key**.

## 3. Ausgangslage: der ChatGPT-Login in Tagwerk

Quelle für alle Angaben dieses Abschnitts ist der Code in `app/Packages/AIKit/Sources/AIKit/` (Stand `c7ff835c`, Branch `chore/check-open-items`), soweit nicht anders vermerkt. Abgleich mit der offiziellen Dokumentation von OpenAI: [Sign in with ChatGPT](https://developers.openai.com/siwc).

### 3.1 Ablauf

| Punkt | Umsetzung in Tagwerk | Beleg |
|---|---|---|
| Verfahren | OAuth 2.0 Authorization Code mit PKCE (S256), öffentlicher Client ohne Client-Secret | `ChatGPTAuth.swift` |
| Authorize-Endpunkt | `https://auth.openai.com/api/accounts/authorize` | `ChatGPTAuth.authorizeEndpoint`; OpenAI-Doku (sign-in) [V] |
| Token-Endpunkt | `https://auth.openai.com/api/accounts/oauth/token` | `ChatGPTAuth.tokenEndpoint`; OpenAI-Doku [V] |
| Herkunft der `client_id` | **Dynamische Selbstregistrierung.** Erstanmeldung mit `client_id=dynamic_agent_client`, `agent_name_hint=Tagwerk` und `ext_agent_host_id` (einmalig erzeugte `urn:uuid:…`, im Schlüsselbund). Der Callback liefert die ausgestellte ID (`oaiapp_…`), die gespeichert und danach für Anmeldung und Token-Tausch benutzt wird. `dynamic_agent_client` wird nie für den Token-Tausch gespeichert. | `ChatGPTAuth.swift`, `ChatGPTSessionStore.swift`; OpenAI-Doku (sign-in) [V] |
| Scopes | `openid profile email offline_access resource.invoke chatgpt.tokens.use.direct`, `resource=https://api.openai.com/v1` | `ChatGPTAuth.scope`; OpenAI-Doku [V] |
| Redirect | `http://127.0.0.1:1455/auth/callback`. Ein kleiner Loopback-Server (`LoopbackServer`, `NWListener`) nimmt den Code entgegen und leitet das Anmelde-Blatt auf `tagwerk://auth/done` um, damit `ASWebAuthenticationSession` sich schließt. Belegter Port 1455 ist ein Fehler. | `ChatGPTLogin.swift`, `LoopbackServer.swift` |
| Token-Laufzeit | Access-Token 1 Stunde, Refresh-Token 30 Tage, jede Erneuerung liefert ein neues Refresh-Token (Rotation) | OpenAI-Doku (token-reference) [V]; Code nimmt 3600 s an, wenn `expires_in` fehlt |
| Erneuerung | Actor `ChatGPTSessionStore`: höchstens eine Erneuerung gleichzeitig, weil das alte Refresh-Token nach Rotation ungültig ist; Erneuerung 5 Minuten vor Ablauf und einmal nach HTTP 401; Abmeldung nur bei `invalid_grant` auf dem Refresh-Pfad | `ChatGPTSessionStore.swift`, `ChatGPTClient.withAuthorization` |
| Speicherung | Ein Schlüsselbund-Eintrag für Access-, Refresh-, ID-Token, Ablauf, `client_id`, Account-ID; Host-ID separat | `ChatGPTTokens.swift` |

### 3.2 Abrechnung und API

- **Verbraucht wird das ChatGPT-Abo des Nutzers, kein API-Key.** Die Fehlercodes heißen `subscription_sharing_usage_limit_exceeded` (HTTP 429) und `subscription_sharing_invalid_user` (401); Tagwerk zeigt dafür „Das Nutzungslimit deines ChatGPT-Abos ist erreicht“ (`ChatGPTErrors.swift`; Codes in der OpenAI-Doku „errors-and-recovery“ [V]).
- Aufrufe gehen an `https://api.openai.com/v1/models` und `/v1/responses`; jede Anfrage trägt `store:false`, `stream:true`, `instructions`, kein `previous_response_id`, kein `max_output_tokens`, keine `temperature`; Erfolg gilt nur mit `response.completed` (`ChatGPTClient.swift`; Einschränkungen in der OpenAI-Doku „preview-limitations“ [V]).
- Die Modelle kommen aus `GET /v1/models` (`visibility == "list"`); die App legt keine Modellnamen fest.

### 3.3 Einordnung der Berechtigung (wichtig für den Vergleich)

- OpenAI beschreibt zwei Wege: (a) „Request a client ID“ nur für ausgewählte kommerzielle Partner mit Warteliste, (b) die Nutzung des ChatGPT-Plans **in Open-Source-Apps oder lokal betriebenen Apps** über die dynamische Registrierung. Bezahlte oder remote betriebene Apps seien nicht Gegenstand dieser Dokumentation [V, sinngemäß].
- Tagwerks Berechtigung beruht damit [A] auf dem Weg (b); der Entwurf begründet das mit dem öffentlichen Repository unter MIT-Lizenz (`docs/superpowers/specs/2026-11-17-tagwerk-design.md` §7). Das Repository ist laut `gh repo view` öffentlich und enthält eine MIT-`LICENSE` [V, am 02.12.2026]; ob OpenAI diese Auslegung („Open-Source-App“) für Tagwerk bestätigt, ist nicht geprüft. Der Vorschau-Status der Funktion ist in der Dokumentation nicht als Datum oder Ende angegeben [V, Negativbefund]; die Seite heißt „Preview limitations“.
- **Auffälligkeit im eigenen Code:** `VoiceDiagnostics` (erreichbar unter Einstellungen › KI › „Sprachdienste prüfen“, nicht auf DEBUG beschränkt) ruft auf Tipp unter anderem `https://chatgpt.com/backend-api/transcribe` sowie `/v1/audio/*` und `/v1/realtime/*` mit dem Plan-Token auf. Die OpenAI-Doku sagt, der Ablauf solle nicht auf ChatGPT-`backend-api`-Endpunkte gerichtet werden, und führt die Transkriptions-API als nicht unterstützt [V, sinngemäß]. Das ist ein eigenes Risiko des Baselines und unabhängig von #336; es wird hier nur genannt, weil der Vergleich in Abschnitt 6 „ToS-Risiko“ bewertet.

### 3.4 Wie die KI-Schicht heute aufgebaut ist (relevant für den Aufwand)

- Die Nahtstelle ist das Protokoll `ResponseStreaming` (`respond(model:instructions:input:tools:jsonSchema:)` → `AsyncThrowingStream<StreamEvent, Error>`) in `Conversation.swift`. Rund ein Dutzend App-Dateien (Planer, Assistent, Mahlzeiten, Einkauf, Rezepte, Notizen, Mail) sprechen dieses Protokoll bzw. `ChatGPTClient` direkt.
- **Nicht** anbieterneutral sind: `AIEnvironment` (fest verdrahtet auf `ChatGPTClient` und `ChatGPTSessionStore`), `InputItem.requestJSON` und `ResponsesStreamParser` (Format der OpenAI-Responses-API), `AIModel` (Felder aus `/v1/models` von OpenAI), `ChatGPTError` und `ChatGPTAuthError` (Texte nennen ChatGPT) sowie die Sprachdiagnose (`VoiceDiagnostics`, nur OpenAI-Endpunkte). Spracheingabe und Vorlesen laufen dagegen über Apple-Frameworks (`SpeechAnalyzer`, `AVSpeechSynthesizer` in `app/Tagwerk/Voice/`) und hängen nicht am Anbieter [V, Repo].
- Der im Entwurf vorgesehene Anbieter-Wechsel (`LLMProvider`, `ClaudeProvider`) wurde **nie gebaut**: Eine Suche nach `ClaudeProvider` und `LLMProvider` im Verzeichnis `app` findet nichts [V, Repo].
- Vergleichswerte aus `TODO.md`: #56 „ChatGPT-Anmeldung und Tokens“ 6 h, #57 „ChatGPT-Antworten mit Streaming und Modellliste“ 5 h.

## 4. Anthropic (Claude)

### 4.1 Darf eine Dritt-App den Claude-Login (Pro/Max) per OAuth nutzen?

**Nein.** Belege:

1. **Claude Code, „Legal and compliance“**, Abschnitt „Authentication and credential use“ (Seite ohne Datum; wörtlich per `curl` geprüft): „Anthropic does not permit third-party developers to offer Claude.ai login into their own applications, or to route requests through Free, Pro, Max, or Ultra plan credentials on behalf of their users. Moreover, developers may not collect, store, or intermediate Claude.ai credentials or session tokens — sign-in to a Claude account must complete through Anthropic's own flow.“ Dieselbe Seite: OAuth-Authentifizierung sei „intended exclusively for purchasers of Claude Free, Pro, Max, Ultra, Team, and Enterprise subscription plans and is designed to support ordinary use of Claude Code and other native Anthropic applications“; Entwickler sollen „API key authentication through Claude Console or a supported cloud provider“ nutzen; Anthropic behalte sich vor, Maßnahmen „without prior notice“ zu ergreifen [V]. URL: <https://code.claude.com/docs/en/legal-and-compliance>.
2. **Nutzungsrichtlinie (AUP)**, wirksam ab 12.11.2026 (wörtlich per `curl` aus dem Seitenquelltext): „Resell, proxy, or otherwise provide access to Claude through unauthorized means, including services that route requests through consumer subscriptions or misrepresent the product or client being used“ [V]. URL: <https://www.anthropic.com/legal/aup>.
3. **Consumer Terms** (laut Abruf wirksam ab 08.10.2025; Zusammenfassung des Abrufwerkzeugs, nicht wörtlich geprüft): Verbot, die Dienste „through automated or non-human means, whether through a bot, script, or otherwise“ zu nutzen, **außer** über einen Anthropic-API-Key oder wo Anthropic es ausdrücklich erlaubt (Abschnitt 3); Zugangsdaten dürfen nicht an Dritte weitergegeben werden (Abschnitt 2) [V, sinngemäß]. URL: <https://www.anthropic.com/legal/consumer-terms>.
4. **Help Center „Logging in to your Claude account“** (sinngemäß): Abo-Kontingente seien für „ordinary use of native Anthropic applications“ gedacht; für Fremdsoftware sei der bevorzugte Weg API-Key oder „linked billing in apps that offer it“; Tools, die ihre Identität gegenüber Anthropic falsch darstellen oder Fremdverkehr gegen Abo-Limits leiten, seien verboten und könnten sanktioniert werden. Anthropic könne nach eigenem Ermessen bestimmte Dritt-Tools für Abonnenten mit aktivierten Usage Credits zulassen und deren Nutzung dann aus den Usage Credits statt aus den Abo-Limits abrechnen [V, sinngemäß]. URL: <https://support.claude.com/en/articles/13189465-logging-in-to-your-claude-account>.

**Uneindeutigkeit, die ich nicht auflösen konnte:** Der Help-Center-Artikel „Use the Claude Agent SDK with your Claude plan“ (Seitenstand 30.10.2026) sagt, Agent SDK, `claude -p` und „third-party app usage“ zählten weiterhin gegen die Abo-Limits; eine geplante Änderung vom 15.06.2026 sei ausgesetzt [V, sinngemäß]. Meine Lesart [A]: Das beschreibt die Abrechnung bei **Anmeldung des Nutzers im unveränderten Claude-Code-Programm** und hebt die Verbote in Punkt 1 und 2 nicht auf; der Artikel selbst sagt nur, dass „third-party app usage“ weiter gegen die Abo-Limits zählt. Die Compliance-Seite erlaubt ausdrücklich, dass sich ein Endnutzer im unveränderten Claude-Code-Binary mit eigenem Abo anmeldet [V]. Ein Freigabeverfahren für eigene App-Anmeldungen ist nirgends dokumentiert.

**Sekundärquellen zur Durchsetzung [S]:** Berichte nennen den 09.01.2026 als Beginn serverseitiger Sperren für Abo-Token in Fremdwerkzeugen (u. a. OpenCode), eine Bedingungs-Ergänzung am 19.02.2026 und Wiederherstellung fälschlich gesperrter Konten. Daten und Umfang widersprechen sich zwischen den Quellen; als Beleg für eine Rechtslage taugen sie nicht, nur als Hinweis, dass die Sperre technisch durchgesetzt wurde.

### 4.2 Gibt es ein offizielles OAuth für Dritt-Apps? Linked billing (Beta)

Ja, aber nicht für Abo-Kontingente.

- **Was es ist** [V]: „Claude Platform OAuth“ mit „Linked billing“, angekündigt am 17.11.2026, Beta (Header `user-profiles-billing-2026-10-01`). Kunden verknüpfen ihre **eigene Claude-Console-Organisation** mit der App; Anthropic berechnet deren API-Nutzung direkt dem Kunden, ohne dass ein API-Key weitergegeben wird. Abgedeckt sind `/v1/messages` und `/v1/chat/completions`. URLs: <https://platform.claude.com/docs/en/manage-claude/oauth-apps/overview>, <https://platform.claude.com/docs/en/manage-claude/oauth-apps/linked-billing>, <https://claude.com/resources/articles/linked-billing-on-claude-platform>, <https://support.claude.com/en/articles/18467110-offer-linked-billing-in-your-platform>, <https://support.claude.com/en/articles/18467148-use-your-claude-platform-account-in-a-third-party-app>.
- **Abrechnung** [V]: nach API-Listenpreis über die Console-Organisation des Kunden (Vorauszahlung oder Rechnung). **Organisationen mit nur einem Claude-Abo können nicht verknüpfen**, ebenso wenig Marktplatz-Abrechnung über AWS, Google Cloud oder Azure. Die monatlichen API-Guthaben von Max, Ultra und Team können Linked-billing-Nutzung **nicht** bezahlen.
- **Warum es für Tagwerk ausscheidet** [V]:
  1. Es braucht einen **Back-End-Server**: Jede Anfrage an `auth.claude.com` trägt ein Token eines Identity Providers (Workload Identity Federation) als Client-Assertion; „Anthropic doesn't issue client secrets for OAuth apps“. Die Anfragen an die Claude-API stellt das Back-End als „operator service account“, oder es gibt pro Kunde ein eigenes Token aus (Seite „credential-for-each-customer“). Tagwerk hat keinen Server.
  2. Die App kann **nicht** mit der Console-Organisation verknüpft werden, die sie besitzt; zum Testen braucht man eine zweite Organisation (wörtlich per `curl` geprüft: „You can't link your app to the Claude Console organization that owns it. To test linked billing as a customer would, use a second Claude Console organization that can link.“). Für eine Einzelnutzer-App sind Betreiber und Zahler dieselbe Person.
  3. Neue Apps starten im Test (bis zu 10 Testnutzer, höchstens 50 US-Dollar pro Monat und Nutzer); zur Veröffentlichung sind Domain-Nachweis und Prüfung durch Anthropic nötig. Die Beta „might not be suitable for production use“.
  4. Der Zugang ist auf Admin- oder Billing-Rollen der Kunden-Organisation beschränkt.
- **Fazit:** Das ist „Sign in with Claude“ im Sinne von „meine API-Rechnung läuft über mein Konto“, nicht im Sinne von „mein Abo wird genutzt“, und es ist für SaaS-Produkte mit Server gebaut.

### 4.3 Alternativen

| Weg | Ergebnis |
|---|---|
| **API-Key des Nutzers** (Claude Console, Eingabe in Tagwerk, Schlüsselbund) | Von Anthropic ausdrücklich der vorgesehene Weg für Entwickler [V]. Abrechnung getrennt vom Abo: „A paid Claude subscription enhances your chat experience, and the Claude API is billed separately“ [V, sinngemäß; <https://support.claude.com/en/articles/9876003>]. |
| **Monatliche API-Guthaben für Abonnenten** | Max: 100 US-Dollar, Ultra: 200 US-Dollar, Team: 20 bzw. 100 US-Dollar pro Platz (bis 500 US-Dollar gepoolt). **Pro, Free und Enterprise sind nicht berechtigt.** Man verknüpft eine Console-Organisation mit dem Abo; das Guthaben läuft am Ende jedes Abrechnungszeitraums ab. Es deckt Claude API, Managed Agents und Agent SDK, nicht Claude Code [V]. URL: <https://platform.claude.com/docs/en/about-claude/api-credits-for-subscribers>. Mit Max oder Ultra bekäme der Nutzer damit legitim „Abo-Wert“ für Tagwerk. |
| **App Attest** (iOS/macOS-App ruft Claude ohne Key) | Offiziell, aber: abgerechnet wird der **Workspace des Entwicklers**, nicht der Nutzer; Token tragen keine Nutzeridentität; nur auf echtem Gerät, mit Apple-Team-ID und App-Attest-Capability; nutzbar über das Swift-Paket „Claude for Foundation Models“ (Beta, iOS 27 Beta, Xcode 27 Beta), das Claude als Modell für Apples Foundation-Models-Framework bereitstellt und ausdrücklich **kein** allgemeiner Messages-Client ist [V]. URLs: <https://platform.claude.com/docs/en/manage-claude/app-attest>, <https://platform.claude.com/docs/en/cli-sdks-libraries/libraries/apple-foundation-models>. Für Tagwerk kaum Gewinn (Entwickler und Nutzer sind dieselbe Person), dafür ein anderes Programmiermodell als `ResponseStreaming`. |

**Aktuelle Modell-IDs** der Claude API (Seite „Models overview“) [V]: `claude-fable-5-2` (8 / 40 US-Dollar je Mio. Token Ein-/Ausgabe), `claude-opus-5-5` (4 / 20), `claude-sonnet-5-5` (2 / 10), `claude-haiku-5-5` (ab 0,10 / 0,50); jeweils 1 Mio. Token Kontext. <https://platform.claude.com/docs/en/about-claude/models/overview>. Der Entwurf nennt `claude-opus-5-5` als Standard und den Header `anthropic-version: 2026-10-21`; Letzteres wurde hier nicht erneut geprüft.

### 4.4 Machbarkeit auf iOS

- **Mit API-Key:** unproblematisch; `URLSession`, `POST https://api.anthropic.com/v1/messages`, Header `x-api-key` und `anthropic-version`, Streaming über SSE [A, bekannte API-Form; Header im Entwurf]. Der Key liegt im Schlüsselbund; er wird vom Nutzer eingegeben und nicht in die App eingebaut. Google warnt vor Schlüsseln **im** App-Paket [V]; Anthropics Foundation-Models-Paket verlangt zum Ausliefern App Attest oder einen eigenen Proxy [V]. Beides betrifft eingebettete Entwickler-Keys und trifft auf einen vom Nutzer eingegebenen Key nicht unmittelbar zu [A].
- **Mit OAuth über das Abo:** Technisch nur durch Nachbau des Claude-Code-Clients (Client-ID und Header von Claude Code) möglich [S]; das ist laut Punkt 4.1 untersagt und fällt unter „misrepresent the product or client being used“.
- **Mit Linked billing:** nicht ohne Server (4.2).

### 4.5 Kosten für den Nutzer, Risiko, Aufwand

- **Kosten:** API-Preise (4.3), plus Abo nur, wenn der Nutzer es ohnehin hat; mit Max/Ultra deckt das monatliche API-Guthaben (100/200 US-Dollar) vermutlich den privaten Verbrauch ab [A; Verbrauch von Tagwerk nicht gemessen].
- **Sperrrisiko:** OAuth über das Abo: **hoch** (Verstoß gegen Compliance-Seite und AUP, Sperre „without prior notice“). API-Key: **gering**, vorgesehener Weg.
- **Aufwand:** siehe Abschnitt 6.

## 5. Google (Gemini)

### 5.1 Kann eine Dritt-App das Google-Konto per OAuth für Gemini nutzen?

Es gibt zwei völlig getrennte Dinge, die in Diskussionen vermischt werden:

**(a) Offizielles OAuth der Gemini API (Generative Language API).**

- Die Seite „Authentication with OAuth quickstart“ [V; <https://aistudio.google.com/docs/oauth>, früher `ai.google.dev/gemini-api/docs/oauth`] sagt: „The easiest way to authenticate to the Gemini API is to configure an API key.“ OAuth sei für strengere Zugriffskontrolle gedacht; die Anleitung nutze „a simplified authentication approach that is appropriate for a testing environment“. Schritte: Generative Language API im Cloud-Projekt aktivieren, Zustimmungsbildschirm (Typ „External“) einrichten, Testnutzer eintragen, OAuth-Client (Desktop) anlegen, Scopes `https://www.googleapis.com/auth/cloud-platform` und `https://www.googleapis.com/auth/generative-language.retriever`. Die vereinfachte Einrichtung löse den Hinweis „Google hasn't verified this app“ aus. Das Beispiel sendet den Header `x-goog-user-project: ${project_id}`; **wer abgerechnet wird, steht auf der Seite nicht** [V, Negativbefund].
- Abrechnung: Der Zugriff auf die Gemini API ist laut Bedingungen nur dann ein „Paid Service“, wenn er über ein Cloud-Projekt mit aktivem Rechnungskonto erfolgt [V, <https://aistudio.google.com/docs/terms>, Fassung vom 23.03.2026]. **Schlussfolgerung:** Aufrufe mit Nutzer-OAuth werden dem angegebenen Cloud-Projekt zugerechnet, also bei Tagwerk dem Projekt des Nutzers selbst [A]. Sekundärquellen stützen das [S].
- **Das Gemini-Abo zählt dabei nicht.** Google AI plans [V, <https://aistudio.google.com/docs/google-ai-plans>]: „Your Google AI plan daily quota applies only within the Google AI Studio web interface.“ (wörtlich per `curl` geprüft). Die Pläne seien „separate from Gemini API usage tiers“. Stattdessen enthalten AI Pro/Ultra monatliche Google-Cloud-Guthaben aus dem Google Developer Program (Pro 10, Ultra 5x 40, Ultra 20x 100 US-Dollar), die in AI Studio zu beanspruchen sind, ein verknüpftes Rechnungskonto und einen **bezahlten API-Key** voraussetzen und 12 Monate gelten; nur der Hauptabonnent eines persönlichen Kontos ist berechtigt. Deep Research und Antigravity-Agenten sind nicht über das Abo-Kontingent gedeckt.

**(b) Die Anmeldung der Gemini CLI / von Antigravity („Login with Google“) mit Fremdsoftware.** Das ist der Weg, der das Abo-Kontingent (Gemini Code Assist, Google AI Pro/Ultra) nutzt, und er ist **untersagt**:

- Wörtlich aus `docs/resources/tos-privacy.md` der Gemini CLI (per `curl` geprüft) [V]: „Directly accessing the services powering Gemini CLI (for example, the Gemini Code Assist service) using third-party software, tools, or services (for example, using OpenClaw with Gemini CLI OAuth) is a violation of applicable terms and policies. Such actions may be grounds for suspension or termination of your account.“ URL: <https://github.com/google-gemini/gemini-cli/blob/main/docs/resources/tos-privacy.md>.
- Die FAQ derselben Dokumentation nennt das Mitbenutzen der Gemini-CLI-OAuth-Anmeldung durch Fremdsoftware einen Verstoß mit möglicher „immediate suspension or termination“ und verweist als unterstütztes Verfahren auf einen API-Key von Vertex AI oder Google AI Studio [V, sinngemäß; <https://github.com/google-gemini/gemini-cli/blob/main/docs/resources/faq.md>].
- Ankündigung der Maintainer vom 27.02.2026: Antigravity-Sperren gegen Nutzer von Fremdwerkzeugen und Proxys; wegen der gemeinsamen Missbrauchserkennung waren auch Gemini CLI und Code Assist betroffen; automatische Wiederherstellung, „If an account is flagged for a second violation of ToS, it will be permanently banned“ [V, sinngemäß; <https://github.com/google-gemini/gemini-cli/discussions/20632>]. Spätere Einträge in derselben Diskussion berichten von neuen Sperren, teils ohne erkennbare Fremdsoftware [S, anonyme Nutzerberichte, nicht prüfbar].
- „Service update“ vom 18.03.2026: strengere Erkennung regelwidriger Nutzung (OAuth mit Fremdsoftware als Beispiel), ab 25.03.2026 Priorisierung nach Lizenz und Kontostatus, Pro-Modelle nur für zahlende Tarife [V, sinngemäß; <https://github.com/google-gemini/gemini-cli/discussions/22970>]. Ob und wie sich das ab Juni 2026 für Pro/Ultra-Abonnenten änderte (Presse berichtet von einer Einstellung), wurde **nicht** an einer Primärquelle bestätigt [S]; die abgerufene FAQ der Gemini CLI sagt weiterhin, Abonnenten von Google AI Pro/Ultra hätten „automatically … higher limits to Gemini Code Assist and Gemini CLI“ [V, sinngemäß], was gegen eine vollständige Einstellung spricht (Fassung ohne Datum).
- Gemini-API-Bedingungen: „You must be 18 years of age or older to use the APIs“; der Dienst sei für Entwickler, „not for consumer use“; im kostenlosen Tarif nutzt Google eingereichte Inhalte zur Verbesserung seiner Produkte und warnt davor, sensible oder personenbezogene Daten einzureichen; im bezahlten Tarif nicht [V, sinngemäß; <https://aistudio.google.com/docs/terms>]. Wer eine API-Client-Anwendung für Nutzer im EWR, der Schweiz oder dem Vereinigten Königreich bereitstellt, darf nur bezahlte Dienste nutzen [V, sinngemäß]; ob das für eine private App einer einzelnen Person greift, bedarf der Auslegung [A, offen].

### 5.2 OAuth-Verifizierung für eine private, nicht veröffentlichte App

- Apps mit **sensitive oder restricted Scopes** brauchen grundsätzlich eine Verifizierung (bis zu 10 Tage bei sensitive); es gibt Ausnahmen, darunter persönliche Nutzung und Entwicklungs-/Testprojekte [V, sinngemäß; <https://developers.google.com/identity/protocols/oauth2/production-readiness/sensitive-scope-verification>].
- **Unverified Apps** sind auf 100 neue Nutzer begrenzt und zeigen den Warnbildschirm [V, sinngemäß; <https://support.google.com/cloud/answer/7454865>].
- **Refresh-Token im Test-Modus** (wörtlich per `curl` geprüft): „A Google Cloud Platform project with an OAuth consent screen configured for an external user type and a publishing status of “Testing” is issued a refresh token expiring in 7 days, unless the only OAuth scopes requested are a subset of name, email address, and user profile…“ [V; <https://developers.google.com/identity/protocols/oauth2#expiration>]. Der Nutzer müsste sich also **wöchentlich neu anmelden**. Weitere Ablaufgründe: 6 Monate ohne Nutzung, Widerruf, Limit von 100 Refresh-Token pro Konto und Client.
- **Offen:** Ob `generative-language.*` und `cloud-platform` als „sensitive“ oder „restricted“ eingestuft sind, konnte nicht aus der Scope-Übersicht ermittelt werden (die Seite führt die Scopes in der abgerufenen Fassung nicht auf). `cloud-platform` gilt allgemein als weitreichend [A]. Ob eine unverifizierte Einzelnutzer-App im Status „In production“ die 7-Tage-Grenze vermeidet, ist **nicht** bestätigt [offen].

### 5.3 Machbarkeit auf iOS

- Google-Seite „OAuth for native apps“ [V für die zitierten Punkte; <https://developers.google.com/identity/protocols/oauth2/native-app>]: PKCE ist Pflicht („Always use PKCE“), `S256` empfohlen; Refresh-Token werden für installierte Apps immer geliefert; die Loopback-Weiterleitung ist **für iOS-Client-Typen veraltet** („DEPRECATED for Android, Chrome app and iOS OAuth client types“); eingebettete Web-Views sind verboten, stattdessen „Google Sign-In for iOS“ oder AppAuth.
- Folge für Tagwerk [A]: Das vorhandene Muster (Loopback `127.0.0.1:1455`) ist für Google **nicht** übertragbar. Nötig wäre ein OAuth-Client vom Typ „iOS“ mit der **umgekehrten Client-ID** als Callback-Schema, das `ASWebAuthenticationSession` direkt annimmt; `SystemWebAuthenticator` ließe sich wiederverwenden, `LoopbackServer` entfiele. Die abgerufene Seite behandelt vor allem Desktop-Clients; die iOS-spezifische Einrichtung wurde nicht an einer iOS-Seite geprüft.
- Technisch ist (a) also machbar, aber ohne Nutzen gegenüber einem Key (siehe 5.1).

### 5.4 Alternative: API-Key

- Key in AI Studio erzeugen; seit 28.05.2026 sind neue Keys „authorization keys“, die an ein Dienstkonto gebunden sind [V, sinngemäß]. Google rät, Schlüssel nicht in Web- oder Mobil-Apps einzubetten („Never expose keys client-side in production“); ein vom Nutzer eingegebener, im Schlüsselbund gehaltener Key ist etwas anderes [A]. Der kostenlose Tarif kann eine Projektverifizierung verlangen [V; <https://aistudio.google.com/docs/api-key>].
- **Kostenloser Tarif ungeeignet für Tagwerk** [A aus V]: Tagwerk sendet Aufgaben, Termine, Mahlzeiten, Gewicht und Notizen; im kostenlosen Tarif werden Inhalte zur Produktverbesserung genutzt (Bedingungen) und die Bedingungen raten von personenbezogenen Daten ab. Realistisch ist nur der **bezahlte** Tarif mit Rechnungskonto.
- **Modelle und Preise** (Seite „Pricing“ ohne Datum; je Mio. Token, Standard-Tarif) [V]: `gemini-3.8-flash` 0,75 / 3,75 US-Dollar bis 31.12.2026, danach 1,50 / 7,50; `gemini-3.5-flash-lite` 0,30 / 2,50; `gemini-3.1-flash-lite` 0,25 / 1,50; `gemini-4-neon` 3 / 15; `gemini-4-hydrogen` 1,50 / 7,50 (kostenlos nutzbar, Inhalte dienen der Produktverbesserung). Als „Stable“ gelistet: `gemini-3.8-flash`, `gemini-3.6-flash`, `gemini-3.5-flash-lite`, `gemini-3.1-flash-lite`; die Gemini-4-Modelle tragen auf der Modellseite weder „Stable“ noch „Preview“. <https://aistudio.google.com/docs/pricing>, <https://aistudio.google.com/docs/models>.
- **Format:** Google bietet eine OpenAI-kompatible Schicht unter `https://generativelanguage.googleapis.com/v1beta/openai/` für **Chat Completions** (Streaming, Funktionsaufrufe, Bildeingabe, strukturierte Ausgabe); die Responses-API wird dort **nicht** erwähnt, und die Schicht steht „still in beta“ [V; <https://aistudio.google.com/docs/openai>]. Tagwerk spricht Responses.

### 5.5 Kosten für den Nutzer, Risiko, Aufwand

- **Kosten:** reine API-Preise; mit Google AI Pro/Ultra bis zu 10 bzw. 40/100 US-Dollar Cloud-Guthaben pro Monat (Developer-Program-Profil, Rechnungskonto und 5 US-Dollar Mindest-Vorauszahlung nötig) [V].
- **Sperrrisiko:** Gemini-CLI/Antigravity-Anmeldung in Tagwerk: **hoch** (ausdrücklicher Verstoß, Sperre des Google-Kontos möglich, das dort auch Mail und Kalender trägt). Offizielles Gemini-API-OAuth oder API-Key: **gering** [A].
- **Aufwand:** siehe Abschnitt 6.

## 6. Vergleich

Alle Aufwandszahlen sind **Schätzungen** [A] und orientieren sich an den Aufwänden der Issues #56 (6 h) und #57 (5 h) im `TODO.md`; sie enthalten Tests, aber nicht Wartezeiten bei Google oder Anthropic.

| Kriterium | ChatGPT (Ist) | Anthropic: Abo-OAuth (Claude-Code-Token) | Anthropic: Linked billing | Anthropic: API-Key | Google: Gemini-CLI-/Antigravity-OAuth | Google: Gemini-API-OAuth | Google: API-Key |
|---|---|---|---|---|---|---|---|
| Offiziell erlaubt für Dritt-Apps | Ja, für Open-Source-/lokale Apps (Vorschau) [V] | **Nein** [V] | Ja, Beta, mit Server [V] | Ja, vorgesehener Weg [V] | **Nein** [V] | Ja, als Testumgebung beschrieben [V] | Ja [V] |
| Verbraucht das Abo des Nutzers | Ja [V] | Ja (technisch) | **Nein**, API-Preis [V] | **Nein**, getrennte Abrechnung; Max/Ultra-Guthaben möglich [V] | Ja (technisch) | **Nein**, Cloud-Projekt [V für Abo-Trennung, A für Zurechnung] | **Nein**; Pro/Ultra-Cloud-Guthaben möglich [V] |
| Kosten für den Nutzer | im Abo enthalten | im Abo | API-Preis | API-Preis | im Abo | API-Preis | API-Preis, kostenloser Tarif nur mit Datennutzung |
| Sperrrisiko | gering bis mittel (Vorschau; Auffälligkeit `backend-api`) | **hoch** [V Verbot, S Durchsetzung] | gering | gering | **hoch** [V, S] | gering [A] | gering [A] |
| iOS-Machbarkeit | umgesetzt (Loopback + `ASWebAuthenticationSession`) | machbar, aber Nachbau fremder Client-ID | **nicht ohne Server** [V] | trivial | machbar, aber Nachbau | machbar, iOS-Client-Typ mit umgekehrter Client-ID; Loopback nicht übertragbar [V/A] | trivial |
| Token-Lebensdauer | Access 1 h, Refresh 30 d, rotierend [V] | n. b. | n. b. | n. b. (Key; Ablauf nicht geprüft) | n. b. | Testing: Refresh 7 d [V] | n. b. (neue Keys sind seit 28.05.2026 an ein Dienstkonto gebunden [V]) |
| Zusätzlicher Aufwand über die gemeinsame Anbieter-Schicht hinaus | – | nicht empfohlen | nicht umsetzbar | 12–16 h (Messages-Format, Tool-Aufrufe, SSE, Modellliste) [A] | nicht empfohlen | 8–12 h über dem Key-Weg, plus Prüf- und Wartezeiten [A] | 10–14 h (kompatible Chat-Completions-Schicht oder native API) [A] |

**Gemeinsame Voraussetzung (einmalig, 6–10 h [A]):** `AIEnvironment` und Fehlertypen anbieterneutral machen, Anbieter-Auswahl und Schlüsselbund-Eintrag für API-Keys in den Einstellungen, anbieterunabhängiges `AIModel`. Ohne diese Arbeit wäre jeder zweite Anbieter ein Sonderfall in jedem Aufrufer von `AIEnvironment`.

**Unterschiede im Format, die den Aufwand treiben** [A, aus bekannten API-Formen; für Anthropic im Entwurf teilweise belegt]: Bei der Responses-API liefert `response.output_item.done` die vollständigen Funktionsaufrufe (Mitschnitt vom 18.11.2026, `feasibility-results.md`); die Messages-API streamt Tool-Argumente als Teil-JSON in Deltas und braucht einen eigenen Sammler; Systemtext, Bildformat und strukturierte Ausgabe (`output_config.format` laut Entwurf) heißen anders. Ob Anthropics `/v1/chat/completions` (in der Linked-billing-Dokumentation erwähnt) und Googles Chat-Completions-Schicht genügend gemeinsame Fläche für **einen** gemeinsamen Adapter bieten, wurde nicht geprüft [offen].

## 7. Verifizierte Fakten und Annahmen im Überblick

| Aussage | Status | Beleg |
|---|---|---|
| Anthropic erlaubt Dritten kein Claude.ai-Login und kein Weiterleiten von Abo-Zugangsdaten | [V] wörtlich | code.claude.com Legal and compliance |
| AUP verbietet Weitergabe von Claude-Zugriff über Verbraucher-Abos | [V] wörtlich | anthropic.com/legal/aup, wirksam 12.11.2026 |
| Linked billing ist Beta, API-abgerechnet, braucht Server, nicht mit eigener Organisation verknüpfbar | [V] | platform.claude.com oauth-apps, Support-Artikel |
| Max 100, Ultra 200 US-Dollar API-Guthaben, Pro nicht | [V] | platform.claude.com api-credits-for-subscribers |
| Gemini-Abo-Kontingent gilt nur im AI-Studio-Web | [V] wörtlich | aistudio.google.com/docs/google-ai-plans |
| Fremdsoftware mit Gemini-CLI-OAuth ist ein Verstoß | [V] wörtlich | gemini-cli `tos-privacy.md` |
| Testing-Status: Refresh-Token läuft nach 7 Tagen ab | [V] wörtlich | developers.google.com oauth2 |
| Loopback ist für iOS-Clients bei Google veraltet | [V] | Google „OAuth for native apps“ |
| Free-Tarif der Gemini API nutzt Inhalte zur Produktverbesserung | [V] sinngemäß | aistudio.google.com/docs/terms |
| Es gibt kein dokumentiertes Verfahren, das Dritt-Apps Abo-OAuth bei Anthropic erlaubt | [V] Negativbefund (keine Fundstelle) | Suche in Anthropic-Dokumentation |
| Sperren, Durchsetzungsdaten (Anthropic 09.01./19.02.2026, Google Juni 2026) | [S] | Blogs, Foren, Presse |
| Gemini-API-OAuth rechnet über das Cloud-Projekt des Nutzers ab | [A] | Folgerung aus Bedingungen und `x-goog-user-project` |
| Aufwandsschätzungen | [A] | Vergleich mit #56, #57 |
| Scope-Einstufung von `generative-language.*` und `cloud-platform` | **nicht verifiziert** | – |
| EWR-Klausel („nur bezahlte Dienste“) gilt für private Einzelnutzer-App | **nicht verifiziert** | – |

## 8. Empfehlung

1. **Für #336 keinen OAuth-Weg bei Anthropic oder Google umsetzen.** Anthropic untersagt die Abo-Anmeldung durch Dritte und bietet als OAuth nur ein serverbasiertes Abrechnungsverfahren; Google bindet das Abo-Kontingent an die eigene Oberfläche, und sein offizielles OAuth ist für eine Einzelnutzer-App ein Umweg gegenüber dem API-Key mit 7-Tage-Token im Test-Modus. Der Nutzen („kein Key nötig“) wiegt weder das Sperrrisiko noch den Aufwand auf.
2. **Falls ein zweiter Anbieter gewünscht ist**, ist die Reihenfolge: (a) Anbieter-Schicht in `AIKit` und `AIEnvironment` anbieterneutral machen; (b) **Claude per API-Key** (das im Entwurf vorgesehene Ausweichziel); (c) optional **Gemini per API-Key im bezahlten Tarif**. Der Nutzer wählt den Anbieter manuell, wie im Entwurf festgelegt („Anbieterwechsel nur manuell, nie automatisch“).
3. **Wenn der Nutzer Claude Max oder Ultra hat**, sollte die Einstellungsseite auf das monatliche API-Guthaben hinweisen (Console-Organisation verknüpfen). So wird der Abo-Wert legitim nutzbar. Mit Pro geht das nicht.
4. **Datenschutz:** Einen Gemini-Key im kostenlosen Tarif nicht zulassen oder deutlich warnen, weil Tagwerk persönliche Daten sendet. Die bestehenden Einwilligungstexte nennen ChatGPT und müssten anbieterabhängig werden.
5. **Unabhängig von #336:** Den Aufruf von `chatgpt.com/backend-api/transcribe` in `VoiceDiagnostics` überprüfen, weil die OpenAI-Dokumentation davon abrät. Dafür ein eigenes Issue anlegen, nicht in #336 behandeln.

## 9. Offene Fragen

1. Hat der Nutzer Claude Max/Ultra (API-Guthaben) oder Google AI Pro/Ultra (Cloud-Guthaben)? Davon hängt ab, ob ein zweiter Anbieter Zusatzkosten verursacht.
2. Welche Rolle soll ein zweiter Anbieter spielen: Ausfallschutz für die ChatGPT-Vorschau oder bessere Qualität für einzelne Funktionen? Das bestimmt, ob ein Umbau der Anbieter-Schicht jetzt lohnt.
3. Sind `https://www.googleapis.com/auth/generative-language.*` und `cloud-platform` „sensitive“ oder „restricted“, und bleibt eine unverifizierte private App im Status „In production“ vom 7-Tage-Ablauf verschont? (Nur relevant, falls Google-OAuth trotz Empfehlung gewünscht ist; Klärung in der Google-Cloud-Console.)
4. Gilt die EWR-Klausel „nur bezahlte Dienste“ für eine private App einer Einzelperson? Auslegung der Gemini-API-Bedingungen oder Rückfrage bei Google.
5. Steht die App-Attest-Capability mit der kostenlosen Personal Team zur Verfügung? Der Spike `docs/superpowers/spikes/2026-11-19-family-controls.md` zeigt, dass Family Controls mit dem Personal Team nicht signierbar ist; für App Attest wurde das nicht geprüft. Nur relevant für den App-Attest-Weg, der hier nicht empfohlen wird.
6. Lässt sich für Anthropic (`/v1/chat/completions`) und Google (OpenAI-Kompatibilitätsschicht) **ein** gemeinsamer Chat-Completions-Adapter bauen, der Streaming, Funktionsaufrufe, Bilder und strukturierte Ausgabe in der von Tagwerk benötigten Form liefert? Das würde den Aufwand für zwei Anbieter senken.
7. Bleibt die Rechtslage bei Anthropic stabil? Der Help-Center-Hinweis vom 30.10.2026 kündigt an, Änderungen vorab mitzuteilen; die Compliance-Seite trägt kein Datum. Die Seiten sollten vor einer Entscheidung erneut gelesen werden.
8. Welche Fassung der Consumer Terms gilt heute? Der Abruf nannte „Effective Oct 8, 2025“; eine neuere Fassung ist nicht ausgeschlossen.

## 10. Quellen (abgerufen am 02.12.2026)

| Nr. | Quelle | URL | Verwendet für |
|---:|---|---|---|
| 1 | Claude Code: Legal and compliance | https://code.claude.com/docs/en/legal-and-compliance | Verbot Dritt-Login, Abo-Token |
| 2 | Anthropic Acceptable Use Policy (wirksam 12.11.2026) | https://www.anthropic.com/legal/aup | Verbot „consumer subscriptions“ |
| 3 | Anthropic Consumer Terms (laut Abruf wirksam 08.10.2025) | https://www.anthropic.com/legal/consumer-terms | Automatisierter Zugriff, Zugangsdaten |
| 4 | Claude Help Center: Logging in to your Claude account | https://support.claude.com/en/articles/13189465-logging-in-to-your-claude-account | Bevorzugter Weg für Fremdsoftware |
| 5 | Claude Help Center: Use the Claude Agent SDK with your Claude plan (Seitenstand 30.10.2026) | https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan | Abo-Limits und Dritt-Apps |
| 6 | Claude Help Center: Paid subscription and API billed separately | https://support.claude.com/en/articles/9876003-i-have-a-paid-claude-subscription-pro-max-team-or-enterprise-plans-why-do-i-have-to-pay-separately-to-use-the-claude-api-and-console | Getrennte Abrechnung |
| 7 | Claude Platform OAuth, Linked billing | https://platform.claude.com/docs/en/manage-claude/oauth-apps/overview ; …/linked-billing ; …/endpoints-and-parameters | Linked billing |
| 8 | Claude Help Center: Offer linked billing in your platform / Use your Claude Platform account in a third-party app | https://support.claude.com/en/articles/18467110-offer-linked-billing-in-your-platform ; https://support.claude.com/en/articles/18467148-use-your-claude-platform-account-in-a-third-party-app | Eigene Organisation nicht verknüpfbar, Eignung |
| 9 | Anthropic: Linked billing on the Claude Platform (17.11.2026) | https://claude.com/resources/articles/linked-billing-on-claude-platform | Ankündigung |
| 10 | API credits for Max, Ultra, and Team plans | https://platform.claude.com/docs/en/about-claude/api-credits-for-subscribers | Guthaben, Pro ausgeschlossen |
| 11 | Claude API: Authentication, App Attest, Apple Foundation Models | https://platform.claude.com/docs/en/manage-claude/authentication ; …/app-attest ; https://platform.claude.com/docs/en/cli-sdks-libraries/libraries/apple-foundation-models | App Attest, iOS-Weg |
| 12 | Claude API: Models overview | https://platform.claude.com/docs/en/about-claude/models/overview | Modell-IDs, Preise |
| 13 | Gemini API: OAuth quickstart | https://aistudio.google.com/docs/oauth | Offizielles OAuth, Scopes |
| 14 | Gemini API: API keys / Terms / Pricing / Models / OpenAI compatibility | https://aistudio.google.com/docs/api-key ; …/terms ; …/pricing ; …/models ; …/openai | Keys, Bedingungen (23.03.2026), Preise, Modelle, Chat Completions |
| 15 | Google AI plans (Gemini API) | https://aistudio.google.com/docs/google-ai-plans | Abo-Kontingent nur in AI Studio, Cloud-Guthaben |
| 16 | Gemini CLI: Terms of Service and Privacy / FAQ | https://github.com/google-gemini/gemini-cli/blob/main/docs/resources/tos-privacy.md ; …/faq.md | Verbot Fremdsoftware mit Gemini-CLI-OAuth |
| 17 | Gemini CLI Diskussionen #20632 (27.02.2026) und #22970 (18.03.2026) | https://github.com/google-gemini/gemini-cli/discussions/20632 ; …/22970 | Sperren, Wiederherstellung, Erkennung |
| 18 | Google Identity: OAuth 2.0 (Ablauf von Refresh-Token) | https://developers.google.com/identity/protocols/oauth2#expiration | 7-Tage-Regel |
| 19 | Google Identity: OAuth 2.0 for native apps | https://developers.google.com/identity/protocols/oauth2/native-app | PKCE, Loopback veraltet für iOS |
| 20 | Google: Sensitive scope verification / unverified apps | https://developers.google.com/identity/protocols/oauth2/production-readiness/sensitive-scope-verification ; https://support.google.com/cloud/answer/7454865 | Verifizierung, 100-Nutzer-Grenze |
| 21 | OpenAI: Sign in with ChatGPT | https://developers.openai.com/siwc und Unterseiten `token-sharing-open-source`, `/sign-in`, `/token-reference`, `/errors-and-recovery`, `/preview-limitations`, `/models-and-inference`, `/request-client-id` | Baseline |
| 22 | Sekundärquellen (nur Hinweis, kein Beleg) | Websuche vom 02.12.2026 zu Sperren und Durchsetzung (Blogs, Foren, GitHub-Issues anderer Projekte) | Abschnitte 4.1 und 5.1, jeweils als [S] markiert |

Interne Quellen: `app/Packages/AIKit/Sources/AIKit/*`, `app/Tagwerk/AI/AIEnvironment.swift`, `app/Tagwerk/AI/VoiceDiagnostics.swift`, `docs/superpowers/specs/2026-11-17-tagwerk-design.md` §7, `docs/superpowers/specs/2026-11-17-phase-2-design.md`, `docs/superpowers/spikes/2026-11-17-feasibility-results.md`, `TODO.md`.
