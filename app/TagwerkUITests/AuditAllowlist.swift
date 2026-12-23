import XCTest

/// Accepted accessibility audit findings. Every entry names the element and the audit type, and says why it is
/// accepted. A finding that needs a design decision points to the section "Designpunkte für #188" of the plan
/// (docs/superpowers/plans/2026-11-19-g3-uitests-a11y.md). Blanket exceptions per audit type are not allowed. The only rule that is not an entry
/// is geometric and narrow: contrast findings of content that lies mostly under a system bar (`underSystemBar`).
@MainActor
enum AuditAllowlist {
    /// Pins the time of day of the app for the audits (see `UITestMode.now`): morning, so the hour grid of "Planen" shows the
    /// seminar, the lunch break, the demo deadline and the "now" line, and "Tagesabschluss" is still reachable. The weekday is pinned to
    /// Sunday, so "Tagesabschluss" always contains the section "Wochenplanung starten" instead of only on the Sundays of the runs.
    static let fixedClockArguments = UITestCase.morningSundayClockArguments

    /// One accepted group of findings of one audit type. `labels` are regular expressions that must match the whole label
    /// (or the identifier) of the element; there is no entry without labels.
    private struct Entry {
        let auditType: XCUIAccessibilityAuditType
        let labels: [String]
        var elementType: XCUIElement.ElementType?
        /// Only on these screens (`currentScreen`); `nil` for every screen.
        var screens: [String]?
        let reason: String
    }

    /// The planner changes the capacity card, but keeps the same date header and fixed time scale.
    /// Match only the header and hour ticks here. Cards, appointments and planner controls remain under audit.
    private static let plannerGridStates = ["Planen › Tag, vor dem Planen", "Planen › Tag, Vorschlag", "Planen › Tag, angewendet"]

    /// The screens that show the hour grid of "Planen": default size and AX5 in dark mode, in the morning run and in the evening run.
    /// "Planen (Tag, Erinnerung)" and its AX5 name are the same grid with the bell on the appointment "Sprechstunde" (`EventReminderMarkUITests`):
    /// the same screen in another state, so the findings that are justified for the grid apply to it as well. The bell has no entry of its own.
    private static let gridScreens = ["Planen (Tag)", "AX5/dark Planen", "Planen (Abend)", "AX5/dark Planen (Abend)",
                                      "Planen (Tag, Erinnerung)", "AX5/dark Planen (Tag, Erinnerung)"]
    /// The day list of "Planen" ("Als Liste zeigen", `AccessibilityAuditDayListUITests`): the same cards and the same bar as the hour grid, with
    /// the rows of the day instead of the grid, and its lower part with the task sections.
    private static let listScreens = withLargeText(["Planen (Liste)", "Planen (Liste, unten)", "Planen (Liste, Mittagspause)"])
    /// The two screens of the pinned evening run (after the end of work): the capacity card with the leftover row on top of the hour grid.
    private static let eveningSheetScreens = ["Tagesabschluss (Abend)", "AX5/dark Tagesabschluss (Abend)"]
    private static let eveningPlanScreens = ["Planen (Abend)", "AX5/dark Planen (Abend)"]
    /// Texts of the entries in the hour grid: titles of the demo events and their time line ("10:00–12:30", with marks after a dot).
    private static let gridCellLabels = [
        "\\d\\d:\\d\\d–\\d\\d:\\d\\d( · .*)?", "Seminar", "Sprechstunde", "Mittagspause", "(⚑ )?Abgabe Kurzbericht",
    ]

    /// The screens of the recipe audits (`AccessibilityAuditRecipesUITests`) in the default size and their AX5/dark names.
    private static let recipeScreens = [
        "Rezepte", "Rezept-Notiz", "Zutaten (Rezept)", "Rezept anlegen (Eingabe)", "Rezept anlegen (Einwilligung)",
        "Rezept anlegen (Bestätigung)", "Einkauf › Rezept hinzufügen", "Einkauf › Rezept hinzufügen (Notiz)",
        "Einkaufsliste › Karte „übersetzen“", "Einkaufsliste › Übersetzung",
        "Einstellungen › Sprachen", "Einstellungen › KI › Sprache", "Einstellungen › Erfassen", "Einstellungen › Einkaufsliste",
        "Einstellungen › Siri & Kurzbefehle",
    ]
    private static let recipeScreensLargeText = recipeScreens.map { "AX5/dark " + $0 }
    /// The page "Siri & Kurzbefehle" in both audit runs.
    private static let siriScreens = ["Einstellungen › Siri & Kurzbefehle", "AX5/dark Einstellungen › Siri & Kurzbefehle"]

    /// The pages of the data backup (`BackupUITests`).
    private static let backupScreens = [
        "Einstellungen › Datensicherung", "Einstellungen › Datensicherung › Was wird gesichert?",
        "Einstellungen › Datensicherung › Verschlüsselung", "Einstellungen › Datensicherung › Sicherheitskopien",
    ]

    /// The pages "Standard-Erinnerungen" and its page "Zeitblöcke" in the default size (`ReminderDefaultsUITests`).
    private static let reminderDefaultsScreens = ["Einstellungen › Standard-Erinnerungen", "Einstellungen › Standard-Erinnerungen › Zeitblöcke"]

    /// A screen name and its name in the large text run (AX5, dark mode).
    private static func withLargeText(_ screens: [String]) -> [String] { screens + screens.map { "AX5/dark " + $0 } }
    /// The screens on which the secondary texts of the first contrast entry were reported (collect runs of 2026-11-25), with
    /// "Erfassen" for its patterns of the capture page; restricting the entry keeps new grey texts on other pages visible.
    private static let secondaryTextScreens = withLargeText([
        "Aufgaben", "Notizenliste", "Rezepte", "Suche", "Einkaufsliste", "Einkaufsliste › Karte „übersetzen“", "Erfassen",
        "Tagesabschluss", "Tagesabschluss (Abend)", "Einstellungen › Suche",
    ]) + gridScreens
    /// The screens that show a single-line text field (`TextField` without a vertical axis) in the audits: the shopping input bar, the
    /// search sheet, the settings search, the manual barcode field and the recipe sheets with a link or quantity field. Multi-line
    /// fields (notes, weekly review) are text views and need no entry.
    private static let textFieldScreens = withLargeText([
        "Einkaufsliste", "Einkaufsliste › Karte „übersetzen“", "Einkaufsliste › Übersetzung",
        "Suche", "Einstellungen › Suche", "Rezepte", "Strichcode (Nummer eingeben)", "Strichcode (nicht gefunden)",
        "Einkauf › Rezept hinzufügen", "Einkauf › Rezept hinzufügen (Notiz)",
        "Rezept anlegen (Eingabe)", "Rezept anlegen (Bestätigung)", "Neue Person",
    ])
    /// The screens with bar buttons, filter marks and quick entry buttons on Liquid Glass (collect runs of 2026-11-25).
    private static let glassButtonScreens = withLargeText([
        "Aufgaben", "Suche", "Erfassen", "Tagesabschluss", "Tagesabschluss (Abend)", "Einkauf › Rezept hinzufügen",
        "Einkauf › Rezept hinzufügen (Notiz)", "Rezept anlegen (Eingabe)", "Strichcode (Nummer eingeben)", "Strichcode (nicht gefunden)",
        // The picker sheets of a GitHub issue: the audit reported only "Abbrechen" on the glass of the bar (run of 2026-11-25).
        "Neue Aufgabe › Repository wählen", "Neue Aufgabe › Projekte",
        // The sheet of the daily advice: "Fertig" on the glass of the navigation bar (CI collect run of 2026-12-06).
        "Rat des Tages (Vorderseite)", "Rat des Tages (Rückseite)", "Rat des Tages (Rückseite, unten)",
        // The sheets of the reading plan (#239): "Abbrechen" in the navigation bar and the prominent button "Anlegen" of the setup sheet
        // (CI runs 48360754711 and 48369002254).
        "Bible Study › Leseplan anlegen", "Bible Study starten (Leseplan)",
    ]) + gridScreens

    /// The sheets of the friends (#427): "Kontakt festhalten", "Neue Person" and the sheet that takes people over, in the default size and in AX5/dark.
    private static let friendSheetScreens = withLargeText(["Kontakt festhalten", "Neue Person", "Personen übernehmen"])

    /// The sheets of the finance area (S2b): "Konto-Blatt" and "Stände eintragen"; with the overview and the history they are the screens
    /// measured with `--collect-all` (run 49066158536 of 2026-12-13, 4 iterations at the default size).
    private static let financeSheetScreens = ["Finanzen › Konto-Blatt", "Finanzen › Stände eintragen"]
    private static let financeScreens = financeSheetScreens + ["Finanzen › Übersicht", "Finanzen › Verlauf"]

    /// The start sheet with the reading plan card and the setup sheet of a plan (#239), in the default size and in AX5/dark.
    private static let readingPlanSheetScreens = withLargeText(["Bible Study › Leseplan anlegen", "Bible Study starten (Leseplan)"])

    private static let entries: [Entry] = [
        // MARK: Contrast (every group needs a colour decision, section "Designpunkte für #188")
        Entry(auditType: .contrast, labels: [
            "zuletzt: „(Römer|Demo Linsensuppe)“ · heute \\d+:\\d+", "HEUTE · KW \\d+", "\\d\\d:00", "Überfällig", "Heute", "·", "Lokal",
            "Aufgaben, 1 offen", "Vergangene Termine", "Durchsucht: 6 Monate zurück, 12 Monate voraus\\.",
            "\\d+ davon ohne Aufwand mit Standarddauer gerechnet", "\\d+ Aufgaben? ohne Uhrzeit · .*", "Pflanzen gießen",
            "Trinkportionen", "heute \\d+:\\d+( · diktiert)?",
            // Section headers of the notes overview and the date groups of the notes list (NF1, NF3), in the tone `secondaryText` like the others.
            "Meine Ordner", "Persönlich", "Angeheftet", "Letzte 7 Tage",
            "(Januar|Februar|März|April|Mai|Juni|Juli|August|September|Oktober|November|Dezember) \\d{4}",
            // Titles and previews of the demo notes (the label of a note preview can have several lines). The preview of a note whose
            // title is a heading line starts with the first body line, so these lines are listed as well.
            "(?s)(Demo Linsensuppe|Portionen: 4|Ideen Hausarbeit|Gliederung|Generelle Gedanken|Literaturliste|Handwerker anrufen|Heute lief die Gliederung gut|Geschenkidee für Lea|Kochbuch oder Konzertkarten|Römer|Allgemeine Stimmung|Alte Einkaufsidee|Ruhig und dankbar\\.|Heizung entlüften|1 Einleitung, 2 Methode, 3 Ergebnisse|Drei Quellen zur Statistik).*",
            "Ganztägig", "Leitfragen einfügen", "Punkte in den Einstellungen anlegen",
            "[A-Z]{2}\\.,? .* · KW \\d+", "Ablauf", "Schlafzeit \\d+:\\d+",
            "Routinen", "Gewohnheiten", "Woche", "Starten", "noch [\\d.]+", "Wasser", "Schritte", "Training · Woche",
            // The line under a hit of the settings search: the pages that lead to the setting (`SettingsSearchResults`).
            "KI", "KI › Spracheingabe und Vorlesen",
            "ab (jetzt · )?\\d+:\\d+ bis \\d+:\\d+ · ganzer Tag .*",
        ], screens: secondaryTextScreens, reason: "Secondary text in the tone `secondaryText` (78 % of the label colour, strand K) on the grouped background or on a card: captions, "
            + "counts, section headers, hour labels. Strand K cut the findings of this group from 279 to 102 in three repetitions each "
            + "(measured with `--collect-all`, see docs/superpowers/reports/2026-11-21-g3-contrast-measurements.md); these patterns were still reported "
            + "in at least one repetition after the change. The audit measures the rendered small text, and 78 % is the value the calculation "
            + "gave (KO1a). Next step (plan K5, step 3): raise the asset value and measure again; not done within the measurement limit of "
            + "three repetitions, and a darker grey changes the look of the default size, so the value is the user's decision (#188)."
            + " Decision D1 (2026-11-25) moved the plain `Text` of the section headers and footers of the shopping list, the evening sheet and "
            + "the settings, recipe, voice and backup pages from the system grey to `secondaryText` (`scripts/check-colors.py` guards these files); "
            + "the value of `secondaryText` stays (D2). Struck because a collect run on the code before the change reported them and two runs "
            + "after it reported none: \"Brot & Backwaren\", \"Kühlregal\", \"Erledigt: Erinnerungen.*\", \"Abend-Checkliste · Schlafzeit .*\", "
            + "\"Brain Dump\" and the footer of \"Zeit mit Gott\"."
            + " Patterns that no finding matched in either measurement stay: the evening runs of the measurement are incomplete (one of three failed "
            + "each time) and earlier runs reported them; only patterns that were reported in every repetition before and in none after were struck."),
        Entry(auditType: .contrast, labels: [
            "heute", "Kalender Demo Uni(, .*)?",
            "„Seminar“ aus „Demo Freigabe“ liegt zur selben Zeit wie „Seminar“\\.", "Künftig immer bei „Seminar“ aus „Demo Freigabe“",
            "Mit ChatGPT planen: in Einstellungen › KI anmelden", "Derselbe Termin\\?", "1 überfällig", "Abgabe Kurzbericht", "Pretest vorbereiten",
            "Deadlines", "in 3 Tagen", "P1",
            "\\d+:\\d+–\\d+:\\d+ · .*", "Tagesabschluss", "morgen", "Klausur Statistik", "Anmeldung Abschlussarbeit", "\\d+ h \\d+ noch frei",
        ], screens: gridScreens + ["Aufgaben", "AX5/dark Aufgaben"], reason: "Text on tinted cards (red deadline card, pink suggestion card), on the translucent bar of the day view and on the capacity line and "
            + "the \"Tagesabschluss\" line of the day card (#268; \"9:00–18:00 · 1 h Pause · …\"), in the tones "
            + "`redText`, `orangeText`, `purpleText` or `secondaryText`. Part of the overdue/deadline texts pass since strand K "
            + "(default size and AX5: 65 findings before, 26 after in three repetitions each, measured before the day card of #268 existed). The tint of the card changes with the content behind the translucent bar, so the "
            + "pair is not fixed by a colour alone (#188, \"Sekundärtexte auf getönten Karten\")."
            + " Decision D4 (2026-11-25) gave the day panel of \"Planen\" and the capacity card a solid `secondarySystemGroupedBackground` instead of "
            + "`.bar` and `.thinMaterial`; \"Ohne Uhrzeit\", \"0 · 0 min\" and \"+N offen\" (the header line of the panel) were reported on the code "
            + "before and in none of two runs after it, and are struck. What remains here is the merge suggestion card on its purple tint and "
            + "texts that do not sit on the card."
            + " Patterns that no finding matched in either measurement stay: the evening runs of the measurement are incomplete (one of three failed "
            + "each time) and earlier runs reported them; only patterns that were reported in every repetition before and in none after were struck."),
        Entry(auditType: .contrast, labels: ["HEUTE · KW \\d+"], screens: listScreens, reason:
            "The eyebrow of the date title in the navigation bar of \"Planen\" (accent colour, caption) on the glass of the bar, over the list that "
            + "scrolls under it: the same element that the entry of the secondary texts above accepts for the hour grid (`HEUTE · KW \\d+`). Reported "
            + "\"nearly passed\" once in the AX5/dark run of the lower part of the day list (full run of 2026-12-06) and in none of the two other "
            + "runs of that screen; the text is a system bar item whose background is the glass over the content of the moment, not a colour of the app."),
        Entry(auditType: .contrast, labels: ["P\\d", "Demo Aufgaben"], screens: ["Aufgaben"], reason: "The priority mark and the section title of the last rows that reach under the translucent tab bar of "
            + "\"Aufgaben\" (frame at the lower edge of the screen, behind the bar). The row \"Bible Study\" above the list moved the rows down, so "
            + "the audit measures the mark against the glass of the bar; it is a position artefact of the demo list, not a colour of the mark itself "
            + "(same group as the other texts on the translucent bar, #188)."),
        Entry(auditType: .contrast, labels: ["7-Tage-Mittel am Ende der Woche.*"], screens: ["Wochenrückblick"], reason:
            "Footer of the weight section of the weekly review at the lower edge of the first screen: measured on 2026-11-25 at the frame "
            + "(16, 807, 370 × 62 pt) on a screen 874 pt high, that is completely behind the translucent tab bar (it starts at about 791 pt), "
            + "so the audit measures the text in `secondaryText` against the glass of the bar, not against the grouped background. Position "
            + "artefact of the demo data, the same group as the last rows of \"Aufgaben\" behind the bar."),
        Entry(auditType: .contrast, labels: [
            "Auswählen", "Getrennt lassen", "Zusammenfassen", "Abbrechen", "Fertig", "Anlegen", "Heute nicht", "Termine", "✓ Erledigte", "Essen", "Trinken", "Training",
        ], screens: glassButtonScreens, reason: "Button and segment texts on Liquid Glass or on bordered tint (navigation bar, filter marks, quick entry). The accent colour "
            + "(`AccentColor`, #005FCC) is not the cause any more: \"Alle\" and the accent texts of the recipe screens pass since strand K. What "
            + "remains is text whose background the system draws and lets the list scroll behind; no own colour to change without replacing the "
            + "system style (#188, \"Schrift auf Liquid Glass\")."
            + " The all-day pill \"Projektwoche\" has a solid fill since D4 (2026-11-25) and was struck after two collect runs that did not report "
            + "it; CI reported it again (see the entry for the translucent bars of \"AX5/dark Planen\" below), so it is not accepted here."
            + " The report of CI run 47474322615 (frame y 155 to 183 pt on \"Planen (Tag)\") was no colour defect either: text and fill measure "
            + "21:1 in the recording, but the page had not been aligned to \"now\" (the demo data arrived after the alignment window), so the pill "
            + "straddled the lower edge of the control row. The test aligns the grid before the audit (`alignDayGridToNow`); the finding is not accepted here."
            + " Patterns that no finding matched in either measurement stay: the evening runs of the measurement are incomplete (one of three failed "
            + "each time) and earlier runs reported them; only patterns that were reported in every repetition before and in none after were struck."),

        Entry(auditType: .contrast, labels: ["Abschließen"], screens: ["Tagesabschluss", "Tagesabschluss (Abend)", "AX5/dark Tagesabschluss (Abend)", "Tagesstart (Freunde)"], reason:
            "Confirmation button of the wrap-up sheet in the navigation bar: the text sits on the Liquid Glass of the bar, whose background "
            + "lets the list scroll behind it. \"Fertig\" was narrower and passed; the longer \"Abschließen\" (#188 TA3) reaches over more of the "
            + "list and is reported (morning and evening run at the default size, and the AX5 run of the evening sheet in dark mode). The system draws the background; same group as \"Verwerfen\" and \"Auswählen\" above (#188, "
            + "\"Schrift auf Liquid Glass\"). The same button reports \"Contrast failed\" on the start sheet with the suggestion of the friends "
            + "(\"Tagesstart (Freunde)\"): 4 of 4 repetitions at the default size (collect run 49006208740 of 2026-12-12)."),
        Entry(auditType: .contrast, labels: [
            "Morgen planen", "30 min zu viel", "Arbeitszeit vorbei · .*", "[A-Z][a-z]\\. \\d+\\. [A-Za-zä]+\\. · .* frei · \\d+ von heute übrig",
            "Unerledigtes verschieben · \\d+ Aufgaben?",
        ], screens: eveningPlanScreens, reason:
            "Texts of the capacity card of today after the end of work (\"Arbeitszeit vorbei\", the next planning day, the leftover row, the "
            + "\"Tagesabschluss\" line). The card has a solid `secondarySystemGroupedBackground` since D4 (2026-11-25; it was `.thinMaterial`), which "
            + "did not remove the group: the next planning day line (\"Do. 26. Nov. · … frei · 1 von heute übrig\"), the leftover row and \"Morgen "
            + "planen\" were still reported after the change (two runs; before the change: one run), so the material was not the (only) cause. "
            + "\"Klausur Statistik\", \"Anmeldung Abschlussarbeit\" and \"Tagesabschluss\" were struck: the entry of the tinted cards above "
            + "lists them as well and is matched first on the same screens, so they could never match here. "
            + "The patterns that no finding matched before or after the change stay until the list is pruned: earlier runs reported them in "
            + "some repetitions and not in others."),

        Entry(auditType: .contrast, labels: [
            "Zuletzt bewegt", "Länger nicht bewegt", "Noch nicht geladen", "Zuletzt bewegt: (heute|gestern|vor \\d+ Tagen)",
            "Keine Bewegung bekannt", "Verlauf je Woche", "Verlauf", "Blockiert", "Blockiert andere", "Überfällig",
            "Frist in den nächsten \\d+ Tagen", "Weitere offene Punkte", "erledigt", "neu", "offen am Ende der Woche", "Zeit",
            "eingeplant", "investiert", "Änderungen in Tagwerk",
        ], screens: ["Projektfortschritt", "Projektseite", "Projektseite Zeit", "Projektseite Änderungen"], reason:
            "Section titles (primary text colour, `ProgressSectionHeader`), the line \"Zuletzt bewegt: …\" of a project row in `secondaryText` "
            + "and the legend of the weekly chart on the grouped background (collect runs of 2026-11-26, one default-size run: the titles "
            + "\"Zuletzt bewegt\" and \"Verlauf je Woche\" and the legend entries \"nearly passed\", the line of the row \"failed\"). The grey of the "
            + "title was changed to the primary colour and is still reported, as the audit reports primary text on other grouped screens "
            + "(entries above and below); the legend is drawn by Swift Charts and takes its colours from the chart scale. Contrast on "
            + "the grouped background is a design question (#188). The patterns of the titles that did not show in the run (they lie "
            + "below the fold) stay for the same reason. The title \"Zeit\" of the time section (stage 2, audit part \"Projektseite Zeit\") "
            + "is the same `ProgressSectionHeader` and was reported \"nearly passed\" in the first run with that part, and so was the legend entry "
            + "\"eingeplant\" of the time chart (the same Swift Charts legend as above; \"investiert\" is the second entry of it). The title "
            + "\"Änderungen in Tagwerk\" of the status history (stage 3, audit part \"Projektseite Änderungen\") is the same header and was "
            + "reported \"nearly passed\" in the first run with that part."),
        Entry(auditType: .contrast, labels: [
            "Der offene Bestand ist aus den Anlage- und Schlussdaten zurückgerechnet\\.",
        ], screens: ["AX5/dark Projektseite Zeit", "AX5/dark Projektseite Änderungen"], reason:
            "The note under the weekly chart of the project page (`.footnote`, `secondaryText` on the grouped background). In the largest "
            + "text size it is 290 pt high (frame 16, -31, 370 x 291 pt in run 48941402178, AX5/dark, part \"Projektseite Zeit\"), so the "
            + "scroll to a clear position cannot keep it out of the bar: 116 of its 260 visible points (45 %) lay behind the navigation bar, "
            + "just below the half that `SystemBarOverlap` ignores, and the audit measured the text against the glass of the bar and reported "
            + "\"Contrast failed\". The next run on the same code was green, and the same text with its whole frame on the grouped background "
            + "passed in the other runs (none of the four repetitions of collect run 48971411294 reported it). Raising the limit of the scroll helper for tall texts "
            + "(`scrollPageClearOfBarEdges`) to 480 pt did not converge in two of four repetitions of run 48978524052, the status history was "
            + "then out of reach. The entry covers this one text only; the colour is the one of the other notes of the page."),
        Entry(auditType: .dynamicType, labels: [
            "erledigt", "neu", "offen am Ende der Woche", "Der offene Bestand ist aus den Anlage- und Schlussdaten zurückgerechnet\\.",
            "eingeplant", "investiert", "Änderungen in Tagwerk", "Eingeplant: Zeitblöcke, die Tagwerk für diese Aufgaben angelegt hat\\.",
            "Investiert: Fokus-Timer und Blöcke bis zum Erledigen in Tagwerk\\.", "Aufgaben, die nicht in Tagwerk bearbeitet wurden, haben keine Zeit\\.",
            "Nur Änderungen, die du in Tagwerk auf diesem Gerät gemacht hast, seit .+\\. GitHub und Erinnerungen speichern keinen Verlauf\\.",
        ], screens: ["Projektseite", "Projektseite Zeit", "Projektseite Änderungen"], reason:
            "The legend of the weekly chart (drawn by Swift Charts, it grows with the text size) and the note under the chart in `.footnote`: the "
            + "audit reports a partial lack of Dynamic Type support, as for single-line `.subheadline` texts on other screens (entries above). "
            + "No clipping in the large text run (the audit of the AX5 run checks the clipping and reports nothing for these texts). Stays on "
            + "the device test list (large text). The part \"Projektseite Änderungen\" scrolls only a little below the time section, so the legend of the "
            + "time chart is on that screen as well and was reported there (stage 3), and so was the title \"Änderungen in Tagwerk\" of the status history. The legend of the time chart (\"eingeplant\", \"investiert\") is the same mechanism, and the three explanation lines under the time section in `.footnote` were reported "
            + "(first run with that part, default size) like the note under the weekly chart. The note under the status history "
            + "(`projectProgress.statusNote`, the same `.footnote` style, three lines) was reported in both attempts of run 46036009837 "
            + "(default size) and not in the first attempt of run 46013173609 on the same view code."),
        Entry(auditType: .dynamicType, labels: [
            "Board", "[^·]+ \\d+( · [^·]+ \\d+)*",
        ], screens: ["Projektseite"], reason:
            "The title and the distribution line of the row \"Board\" at the head of the project page (#355, `ProjectBoardEntryRow`: `.body` and "
            + "`.subheadline` texts in a `NavigationLink`, the same styles as the rows of the overview). Reported \"partially unsupported\" in both "
            + "collect runs of 2026-12-03 on the commit with the row (`AccessibilityAuditUITests/testAuditProjectProgress`, default size; one "
            + "finding for each of the two texts, always the same two frames) and in every run of 2026-12-02 that had the row; not in two "
            + "runs of the commit before the row. Moving the `accessibilityElement` modifier (outside the link, inside it, as combine, hiding "
            + "the texts and labelling the link), `fixedSize` on both texts and a height of the distribution bar that scales with the text size "
            + "(collect run 2 of 2026-12-03) did not change it, so it is the mechanism of the rows of \"Aufgaben\" (entries above: title and "
            + "second line of a `NavigationLink` row), not the wiring or a fixed height of the row. The AX5 run (collect run of 2026-12-03) "
            + "checks the clipping and reports nothing for the page that is not already accepted. Stays on the device test list (large text)."),
        Entry(auditType: .dynamicType, labels: [
            "Eingeplant", "Investiert", "Offene Schätzungen",
            "–|Kein Kalenderzugriff|Keine Schätzungen|\\d+ h( \\d+ min)?|\\d+ min|.+ · \\d+ mit, \\d+ ohne Schätzung",
        ], screens: ["Projektseite", "Projektseite Zeit", "Projektseite Änderungen"], reason:
            "The three value rows of the time section (`ProjectProgressDetailView.valueRow`: a `LabeledContent` of two `Text`s in the text styles "
            + "of a list row, wrapped in one accessibility element). Reported \"partially unsupported\" once, for \"Investiert\" and its value \"4 h\" "
            + "(frames 70 x 20 and 25 x 20 pt at the default size), in run 47756898541 of 2026-12-07 (`AccessibilityAuditUITests/testAuditProjectProgress`, "
            + "part \"Projektseite Zeit\"); the same view code passed in runs 47747298521 and 47747385513 and in four repetitions of run 47783484521 "
            + "(4 of 4), and the change of that run (neighbour pages of `PagedContainer`) does not reach the project page, which is pushed from the "
            + "list and not paged. So it is the behaviour of the audit that the entries above record for other rows of lists (a text is named in one run "
            + "and not in the next, with its frame and without a defect that the size shows). Which of the three rows is named varies, so the three "
            + "titles and their values are accepted together. Stays on the device test list (large text)."),
        Entry(auditType: .dynamicType, labels: [
            "Spalten und Felder wie in der Ansicht „.+“ auf GitHub\\.", "Stand: .+",
        ], screens: ["Projekt-Board", "Projekt-Board Erledigt"], reason:
            "The two footnotes at the end of the board (#355): the line \"Spalten und Felder wie in der Ansicht … auf GitHub.\" and \"Stand: …\", "
            + "both `.footnote` rows in `.secondaryText` of a section of their own, the same construction as the footer of the project page (`footerSection`) "
            + "and the notes under the charts (entries above). Reported \"partially unsupported\" in both default-size collect runs of 2026-12-03 "
            + "(`testAuditProjectProgress`: board with the column Ready in both runs, with the column Done in the second), always these two "
            + "texts and no other element of the board (not the cards, the bar or the notes of other kinds). Putting them in a section footer "
            + "instead of rows (collect run 2) did not change it. The AX5 run reports nothing for the board that is not already accepted (clipping and contrast; the "
            + "page grows with the text size). Stays on the device test list (large text)."),
        Entry(auditType: .dynamicType, labels: [
            "Standard-Anspruch je Liste", "Abwechslung", "Fokuslänge", "Erholung",
        ], screens: ["Einstellungen › Tagesplaner"], reason:
            "The section title \"Standard-Anspruch je Liste\" and the labels of the rows \"Abwechslung\", \"Fokuslänge\" and \"Erholung\" of the page "
            + "Einstellungen › Tagesplaner (day planner S2, `DayPlannerSettingsView`: a segmented picker and two menu pickers in a grouped `Form`, "
            + "all in the text styles of a list row). Reported \"partially unsupported\" for \"Standard-Anspruch je Liste\", \"Abwechslung\" and "
            + "\"Erholung\" in run 49025211331 (`AccessibilityAuditTaskLoadUITests/testAuditDayPlannerSettings`, default size, first run with the "
            + "page); the same finding the entries above record for the labels of list rows and section titles (a text is named in one run and "
            + "not in the next, without a defect that the size shows). \"Fokuslänge\" is the same row construction and did not show in that run. "
            + "The AX5 run of the page (`AccessibilityAuditTaskLoadLargeTextUITests/testAuditDayPlannerSettingsLargestTextAndDark`, clipping and "
            + "contrast) reports nothing, so every text grows and fits. Stays on the device test list (large text)."),
        Entry(auditType: .textClipped, labels: [
            "Eingeplant: Zeitblöcke, die Tagwerk für diese Aufgaben angelegt hat\\.",
            "Investiert: Fokus-Timer und Blöcke bis zum Erledigen in Tagwerk\\.",
            "Aufgaben, die nicht in Tagwerk bearbeitet wurden, haben keine Zeit\\.",
            "Nur Änderungen, die du in Tagwerk auf diesem Gerät gemacht hast, seit .+\\. GitHub und Erinnerungen speichern keinen Verlauf\\.",
        ], screens: ["Projektseite", "Projektseite Zeit", "Projektseite Änderungen"], reason:
            "The three explanation lines under the time section (stage 2, `.footnote` in a section of their own like the footer of the page). "
            + "The first line was reported \"may be clipped at larger Dynamic Type sizes\" in one full run under load (2026-11-26, frame 370 x 64 pt "
            + "for three lines) and not in four single runs of the audit class; the page is a list that grows with the text size, and the "
            + "large text run (AX5) checks the clipping and reports nothing for these lines. The note under the status history "
            + "(`projectProgress.statusNote`, the same `.footnote` style, three lines, frame 370 x 82 pt in the middle of the screen, part "
            + "\"Projektseite Änderungen\") was reported the same way in the first attempt of UI shard 3 of run 48415217080 (load above 130) and "
            + "passed in its retry and in the shards of the runs before and after it; it already stands in the Dynamic Type entry above. "
            + "Stays on the device test list (large text)."),
        Entry(auditType: .contrast, labels: [
            "Mit ChatGPT besprechen", "Britisches Englisch", "Markennamen lassen",
            "Senden gibt die Namen deiner offenen Artikel, die Übersetzung mit deinen Änderungen und deine Nachricht an ChatGPT\\. Mengen gehen nicht mit\\.",
        ], screens: ["Einkaufsliste › Übersetzung", "AX5/dark Einkaufsliste › Übersetzung"], reason:
            "Header, footer and quick replies of the follow-up section of the translation preview (plan ki-vorschlaege-anpassen, task D5): "
            + "the header and the footer in `secondaryText` (the tone of strand K) and the quick replies of the shared follow-up bar, on the "
            + "grouped background of the half-height sheet. Decision D3 (2026-11-25) changed the quick replies from the system `.bordered` "
            + "style with `.tint(.purple)` to `purpleText` on a 15 % purple tint (`FollowUpChipButtonStyle`). The audit still reports the two "
            + "chips in the default size and at AX5 and the footer at AX5 (2 findings per chip before the change, 2 after), as it reports every "
            + "text of this sheet, including the primary text of \"Milk\" and \"Milch\" below; the measurement on this sheet is the cause, not "
            + "the colour pair (#188, \"Schrift auf Tönung\")."),

        Entry(auditType: .contrast, labels: [
            "Mit ChatGPT besprechen", "Senden gibt das Rezept .*", "Fehlt etwas\\?",
        ], screens: recipeScreens + recipeScreensLargeText, reason:
            "Header, footer and quick replies of the follow-up section of the recipe sheets (plan ki-vorschlaege-anpassen, task D2): the "
            + "header and footer in `secondaryText` and the quick replies of the shared follow-up bar on the grouped background. Decision D3 "
            + "(2026-11-25) changed the quick replies to `purpleText` on a 15 % purple tint (`FollowUpChipButtonStyle`); \"Ohne Gewürze\" and "
            + "\"Mengen runden\" were reported on the code before and in none of two runs after the change and are struck. \"Fehlt etwas?\" is "
            + "still reported (1 finding before, 1 after per run) with the same text colour as the struck chips, so it is a measurement or "
            + "position effect (the chip at the right edge of the row), not the colour pair (#188, \"Schrift auf Tönung\")."),
        Entry(auditType: .contrast, labels: ["\\d+\\. .*"], screens: ["Rezept anlegen (Bestätigung)", "AX5/dark Rezept anlegen (Bestätigung)"], reason:
            "Steps of the recipe on the confirmation of \"Rezept speichern\" (plan ki-vorschlaege-anpassen, task D2): with the follow-up section "
            + "above them the list is longer than the screen, and the audit measures the rows that lie partly under the translucent bottom bar "
            + "with \"Rezept speichern\" against the material of the bar (primary text, normally 15:1 on the grouped background). The row "
            + "scrolls clear of the bar; the finding is the measurement on the material, like the other rows under a bar."),
        Entry(auditType: .contrast, labels: gridCellLabels, screens: gridScreens, reason:
            "Title of the grey entries of the hour grid of \"Planen\" (\"Sprechstunde\", \"Mittagspause\"): primary text on the event colour at "
            + "24 % (grey). The time line (`gridTimeText`, 85 %, KO3a) and the titles on blue, green and red pass since strand K; the grey "
            + "tint is the colour code of the grid (break, appointment without calendar colour), and the audit still reports its title in "
            + "default size (6 findings before, 4 after, three repetitions each). Contrast on tint is a design question (#188)."),

        // MARK: Dynamic Type
        Entry(auditType: .dynamicType, labels: [
            #"\d\d:00"#, #"HEUTE · KW \d+"#, #"[A-Z][a-zäöü]+, \d+\. [A-Z][a-zä]+\.?"#,
        ], screens: plannerGridStates, reason:
            "Same time-proportional hour ticks and width-fitted date title as Planen (Tag) below (#188, PL16b). "
            + "Run 49708935747 identified these labels in the three states of the same day. The AX5 audit stays separate."),
        Entry(auditType: .dynamicType, labels: ["\\d\\d:\\d\\d"] + gridCellLabels, screens: ["Planen (Tag)", "Planen (Abend)", "Planen (Tag, Erinnerung)"], reason:
            "Hour labels and entries of the hour grid of \"Planen\": the grid is time-proportional (fixed height per hour), so its texts are "
            + "text styles but cannot grow with the size; the audit reports the partial support. Plan g3-uitests-a11y: the grid stays "
            + "proportional, visibility at large sizes is decided in #188; the full text is in the accessibility label of each entry."),
        Entry(auditType: .dynamicType, labels: ["\\d\\d:\\d\\d", "Mittagspause", "\\d+ h( \\d\\d)?|\\d+ min"], screens: listScreens, reason:
            "Time, title and duration of the row \"Mittagspause\" of the day list (`TimelineLine`, text styles `.caption` and `.body`, no fixed font or "
            + "line limit). The audit reports the three texts of this row at their default frame (103 x 20 pt, 16 x 14 pt) in the pass with the larger "
            + "size, in the same run in which the other rows (\"Seminar\", \"Abgabe Kurzbericht\") pass; the row lies at the lower edge of the screen "
            + "in the pinned morning run. The texts do grow: in a run with the size forced inside the app (`-TagwerkUITestTextSize`, frames of the "
            + "static texts read from the accessibility tree) \"Mittagspause\" measures 103 x 20 pt at the default size, 193 x 39 pt at AX2 and 306 x 63 pt "
            + "at AX5 (wrapping, not clipped), \"1 h\" 16 x 14, 32 x 31 and 52 x 51 pt, \"12:00\" 34 x 14 pt and 115 x 51 pt at AX5 (above the title since "
            + "the layout change of `TimelineLine`, before it 36 x 204 pt in a column of 48 pt). The AX5 audit of the list reports no clipping. A "
            + "partial lack of support that a text does not show in the measurement of its own size is the behaviour of the audit that the entries "
            + "for the rows of \"Aufgaben\" and \"Suche\" above record for lists as well."),
        Entry(auditType: .dynamicType, labels: ["Nutze „Heute“ unten oder „Einplanen“ im Menü einer Aufgabe\\."], screens: ["Planen (Liste)"], reason:
            "The hint of the empty section \"Geplant ohne Uhrzeit\" of the day list (`TaskSections`: a plain `Text` in `.subheadline` in a list row, no "
            + "fixed font size, line limit, scale factor or frame). The audit reports it as \"partially unsupported\", but the text does grow: frames read "
            + "from the accessibility tree in runs with the size forced inside the app (`-TagwerkUITestTextSize`, 2026-12-06) are 370 x 68 pt at the "
            + "default size, 370 x 138 pt at AX2 and 370 x 321 pt at AX5 (wrapping onto more lines at the same width; the header above it measures "
            + "40, 60 and 145 pt). The report does not depend on the position: the Dynamic "
            + "Type check alone named the hint in every state of the list in which it was on the screen (top of the hint at 225, 248, 386 and "
            + "638 pt on the 874 pt screen; 6 passes at 4 positions), and with it the other plain `Text` of two lines of the page, the footer \"„Heute“ legt die "
            + "Aufgabe für heute fest; …\" (also built by `DayPanelText`), and not the one-line section headers. It is the behaviour of the audit that "
            + "the entries for single-line `.subheadline` texts of \"Aufgaben\" and the lunch break row above record for lists. "
            + "Variants of the hint (`.body` instead of `.subheadline`, `.frame(maxWidth: .infinity)`, `.fixedSize(horizontal: false, vertical: true)`, the text "
            + "without the quotation marks, `Text(LocalizedStringKey(…))`) were each named in three of three passes of the Dynamic Type check alone "
            + "(run 47701814709, CI), so neither the font style, the frame, the quotation marks nor the way the string is built decides it. "
            + "In the combined pass of CI the findings of the "
            + "Dynamic Type check come with or without their element (see `audit`): the eight findings without an element of the first pass "
            + "were unconfirmed in each of the eight launches of run 47687717825, while this finding came with its element in all three passes "
            + "of run 47680398449 (host load 216 to 258) and failed the test. Stays on the device test list (large text)."),
        Entry(auditType: .dynamicType, labels: [
            "HEUTE · KW \\d+", "[A-Z][a-z]\\. \\d+\\. [A-Z][a-zä]+\\.", "[A-Z][a-zäöü]+, \\d+\\. [A-Z][a-zä]+\\.?", "Auswählen",
        ], screens: ["Aufgaben"] + gridScreens + listScreens, reason:
            "The date title in the bar of \"Planen\" is fixed in size on purpose (a toolbar item gets no width; it shows the longest form that "
            + "fits next to the bar buttons, measured in the font of the title, see PlanHeaderText.displayedTitle, PL16b; the full form "
            + "\"Samstag, 21. Nov.\" is the same element as the shorter ones that were listed here before); \"Auswählen\" is a system bar button. "
            + "Header design: #188 / #175."),
        Entry(auditType: .dynamicType, labels: [
            "Punkte in den Einstellungen anlegen", "(Morgen|[A-Z][a-z]\\.) planen", "Abschließen", "Brain Dump", "Leitfragen einfügen", "\\d+\\.\\d+\\.", "Wochenplanung starten",
            "Tagebuch schreiben", "Bible Study starten", "Zuletzt: .*", "Leseplan: .*", "Unerledigtes verschieben · .*",
            "Andere …",
        ], screens: ["Tagesabschluss", "Tagesabschluss (Abend)"], reason: "Texts of the evening sheet (hint line, buttons, date of the next planning day, the rows of "
            + "\"Zeit mit Gott\", the leftover row with `.subheadline` that wraps) report a partial lack of Dynamic Type support; no fixed frame, line limit or fixed font in the code, 15 view "
            + "variants gave the same findings, no clipping in the large text run. Stays on the device test list (largest text size). The chip \"Andere …\" of the question \"Wen hast du heute gesehen?\" "
            + "(`FriendEveningSection`: one `.subheadline` text, no fixed frame width, line limit or fixed font) was reported in run 49000004102 (CI, default size, "
            + "frame 93 x 44 pt); the same view grows in the AX5 run (`FriendsEveningLargeTextUITests`), which checks the clipping and the contrast."),
        Entry(auditType: .dynamicType, labels: ["Jonas", "David", "Ben", "Nina", "Opa Karl", "Lea", "Paul", "Tim"], screens: ["Tagesabschluss (Abend)"], reason:
            "The names on the chips of the question \"Wen hast du heute gesehen?\" (the invented friends of `FriendsUITestCase`, in the shown order): each chip is a "
            + "`Menu` with a primary action in the style `.borderlessButton`, so the system draws its label; the audit reports all eight names as \"partially "
            + "unsupported\" in run 49011525499 (CI, default size), while the same chips as plain buttons with a context menu were not reported in run 49000004102 (only \"Andere …\" was). The text is one "
            + "`.subheadline` line without a fixed frame width, line limit or fixed font, and the chips stand one below the other at accessibility sizes; "
            + "`FriendsEveningLargeTextUITests` checks the clipping, the contrast and the height of the chip at AX5."),
        Entry(auditType: .dynamicType, labels: ["Bible Study", "Zuletzt: .*", "Leseplan: .*", "Sitzung läuft · .*"], screens: ["Aufgaben"], reason:
            "Title and second line of the row \"Bible Study\" in \"Aufgaben\" (where the last session ended): `.subheadline` in the same entry label as the "
            + "row of the notes, so it grows with the text size and is not clipped in the large text run; the audit reports a partial lack of "
            + "support for single-line `.subheadline` texts from run to run, as for the evening sheet above. Stays on the device test list (large text)."),
        Entry(auditType: .dynamicType, labels: ["Projektfortschritt", "\\d+ Projekte( · ruhend: \\d+)?"], screens: ["Aufgaben"], reason:
            "Title and second line of the row \"Projektfortschritt\" in \"Aufgaben\": the same `entryLabel` as the rows of the shopping list, the notes and "
            + "\"Bible Study\" (title in `.body`, second line in `.subheadline`, both text styles that grow with the text size and are not clipped in the "
            + "large text run); the audit reports a partial lack of support for the row from run to run, as for the \"Bible Study\" row above. "
            + "Stays on the device test list (large text)."),
        Entry(auditType: .dynamicType, labels: [
            "P1", "Ältere Termine durchsuchen · vor .*", "Durchsucht: 6 Monate zurück, 12 Monate voraus\\.",
        ], screens: ["Suche", "Aufgaben"], reason: "Priority capsule and the hint rows of the search sheet use text styles; the audit still reports a partial lack of "
            + "support. Not reproduced by eye in the large text run (no clipping there); stays on the device test list."),

        Entry(auditType: .dynamicType, labels: ["DE", "EN"], screens: ["Einkaufsliste", "Einkaufsliste › Karte „übersetzen“"], reason:
            "Language mark of the shopping list (\"DE\"/\"EN\" in the input field): a capsule with a text style (caption2), like the priority "
            + "capsule above; the audit reports a partial lack of support. The mark keeps its 44 pt hit area and has a full VoiceOver label "
            + "(\"Sprache der Einkaufsliste …\"); not reported in the large text run. Stays on the device test list (large text)."),

        Entry(auditType: .dynamicType, labels: [
            "Britisches Englisch", "Markennamen lassen", "Ohne Gewürze", "Mengen runden", "Fehlt etwas\\?",
        ], screens: ["Einkaufsliste › Übersetzung"] + recipeScreens, reason:
            "Quick replies of the follow-up of the translation preview and of the recipe sheets (plan ki-vorschlaege-anpassen, tasks D2 and D5): bordered buttons with a text "
            + "style in a horizontal scroll row, shared with the quick replies of \"Tag planen\" (`FollowUpBar`). The audit reports a partial "
            + "lack of support in some runs (it does so for different texts of the screen from run to run); the buttons grow with the text size "
            + "and are not clipped in the large text run. Stays on the device test list (large text)."),

        // MARK: Text clipped
        Entry(auditType: .textClipped, labels: ["Überfällig", "Heute", "fällig \\d\\d\\.\\d\\d\\.", "Bericht überarbeiten"], screens: ["Planen (Liste, unten)"], reason:
            "The section \"Überfällig\" at the lower edge of the day list at the default size (header, title, due date and the button \"Heute\" of the "
            + "row \"Bericht überarbeiten\", frames y 687 to 778 pt, 13 pt above the tab bar). The audit reports clipping at larger sizes for exactly these "
            + "four texts and for no text of the rows above (\"Heute offen, nicht zugeordnet\" with the same row layout). The texts are not clipped: the "
            + "large text run of the same part of the list (`AX5/dark Planen (Liste, unten)`, same code, after the layout change of the row that "
            + "puts the button under the texts and lifts the line limit at accessibility sizes) reports no clipping, and its screenshot shows title, "
            + "due date and button in full on four lines. The report is bound to the position at the lower edge, as the Dynamic Type finding of the "
            + "lunch break above."),
        Entry(auditType: .textClipped, labels: [
            "Warum bringt Kritik selten eine Verhaltensänderung\\?",
            "Kritik macht Menschen defensiv\\. Sie rechtfertigen sich, statt nachzudenken, und merken sich vor allem die Kränkung\\.",
            "Bevor du kritisierst: frag dich, warum der andere so gehandelt hat\\. Verstehen bringt mehr als Urteilen\\.",
        ], screens: ["Rat des Tages (Vorderseite)", "Rat des Tages (Rückseite)"], reason:
            "Question and two paragraphs of card 1 (the UI tests pin it with `-TagwerkUITestAdviceCard 1`) at the default size: plain `Text` of two to three lines, direct children "
            + "of the face of the card in a `ScrollView` with no fixed height and `fixedSize(horizontal: false, vertical: true)`. The audit reports its generic "
            + "warning \"may be clipped at larger Dynamic Type sizes\" in 3 of 3 iterations of a repeat series (CI run 47714911934), always for the texts of "
            + "two lines or more and for none of the shorter ones, whatever the nesting of the stacks (flattened in the commit before). The texts are "
            + "complete on the screenshots of the card (default size and AX5/dark, CI run 47699716611: front, back and the lower part of the back); "
            + "at AX5 the audit does not report them. Large text is checked by `AccessibilityAuditAdviceLargeTextUITests`."),
        Entry(auditType: .textClipped, labels: ["Teil \\d · .+"], screens: ["AX5/dark Rat des Tages (Alle Karten)"], reason:
            "Part heading of the list of all cards at AX5 (\"Teil 1 · Grundregeln im Umgang mit Menschen\"): a `Text` with `fixedSize(horizontal: false, "
            + "vertical: true)` in a `Section` header, so it wraps to as many lines as it needs and is not cut (the same fix removed the real cut-off of the "
            + "part line of the card, confirmed on a screenshot of CI run 47699716611). The audit reports its generic warning \"may be clipped at larger "
            + "Dynamic Type sizes\" for the header in 3 of 3 iterations (CI run 47714911934); the list scrolls, so the header is reached in full."),
        Entry(auditType: .textClipped, labels: ["Britisches Englisch", "Markennamen lassen"], screens: ["Einkaufsliste › Übersetzung", "AX5/dark Einkaufsliste › Übersetzung"], reason:
            "Quick replies of the follow-up of the translation preview (plan ki-vorschlaege-anpassen, task D5): bordered buttons in a horizontal "
            + "scroll row (`FollowUpBar`, shared with the quick replies of \"Tag planen\"). The row scrolls sideways, so a chip wider than the "
            + "screen is reached by swiping and its text is complete; the audit reports the chip at the edge of the visible area. Large text is "
            + "checked on the device (large text test list)."),
        Entry(auditType: .textClipped, labels: [
            "Mit ChatGPT planen: in Einstellungen › KI anmelden", "\\d+ davon ohne Aufwand mit Standarddauer gerechnet", "\\d+ Aufgaben? ohne Uhrzeit · .*",
            "zuletzt: „(Römer|Demo Linsensuppe)“ · heute \\d+:\\d+", "Wochenrückblick", "Punkte in den Einstellungen anlegen",
            "Ältere Termine durchsuchen · vor .*", "ab (jetzt · )?\\d+:\\d+ bis \\d+:\\d+ · ganzer Tag .*",
        ], screens: withLargeText(["Aufgaben", "Suche", "Erfassen", "Tagesabschluss"]) + eveningSheetScreens + gridScreens, reason: "Reported in the default size for texts that are shown completely on the screenshot of the run (cards of \"Planen\", "
            + "entry rows of \"Aufgaben\", \"Erfassen\"). Not reproducible by eye; stays on the device test list (large text). The work hours "
            + "line of the capacity card (\"ab jetzt · 9:30 bis 18:00 · ganzer Tag 4 h 30 frei von 4 h 30\", a plain `Text` in `.caption` "
            + "that wraps) was reported in the nightly runs of 2026-11-30 and 2026-12-01 (frame 333 × 14 pt) and not in a local run of "
            + "`testAuditDefaultSizeCoreTabs` on 2026-12-02 with the same pinned clock."),
        Entry(auditType: .textClipped, labels: ["\\d+\\.[–-][^ ]+ [A-Za-zä]+\\.?", "\\d+\\. [A-Za-zä]+\\.?\\s*[–-]\\s*.*"], screens: ["Wochenrückblick"], reason:
            "Week title of the weekly review (\"23.–29. Nov.\"): the title of `PageTitleLabel`, one line in `title3.bold()` that shrinks to 80 % "
            + "(a week across two months, \"30. Nov. – 6. Dez.\", is formatted with thin spaces U+2009 around the dash, hence `\\s*`; the "
            + "pattern with plain spaces never matched it, and the nightly runs of 2026-11-30 and 2026-12-01 reported the title) "
            + "(the component of the day and week headers, #188 / #175). Measured on 2026-11-25 at the frame (36, 183, 115 × 24 pt): the title is "
            + "complete on the screenshot of the run; the audit reports its generic warning \"may be clipped at larger Dynamic Type sizes\". The AX5 "
            + "run of the same screen (\"AX5/dark Wochenrückblick\") reports nothing for it. Stays on the device test list (large text)."),
        Entry(auditType: .textClipped, labels: ["Unerledigtes verschieben · \\d+ Aufgaben?"], screens: eveningPlanScreens + eveningSheetScreens, reason:
            "Row \"Unerledigtes verschieben\" (`LeftoverLine`): the text wraps (`fixedSize(horizontal: false, vertical: true)`) and the row is at least "
            + "44 pt high. Checked on the frames of the findings: 266 × 18 pt (one line) in the capacity card at the default size, 206 × 38 pt "
            + "(two lines, nothing cut) in the wrap-up. The audit reports its generic warning \"may be clipped at larger Dynamic Type sizes\" "
            + "for the row; the AX5 run of the capacity card (screen \"AX5/dark Planen (Abend)\") reports nothing for it."),
        Entry(auditType: .textClipped, labels: ["(?s)Erledigt: Erinnerungen.*"], screens: ["AX5/dark Tagesabschluss (Abend)"], reason:
            "Footer of the wrap-up in the AX5 run of the evening sheet. Checked on the frame of the finding: 370 × 217 pt, completely inside the "
            + "screen (874 pt high), so the text wraps and nothing is cut; the audit reports its generic warning \"may be clipped at larger "
            + "Dynamic Type sizes\". Stays on the device test list (large text)."),
        Entry(auditType: .textClipped, labels: ["[\\d.]+ / [\\d.]+", "[\\d,]+ l / [\\d,]+ l"], screens: withLargeText(["Erfassen"]), reason:
            "Steps and water values of \"Erfassen\" in the largest text size: single-line summary cells of the same tile row (the water "
            + "value was first reported on 25.11.2026 at frame 152.7 × 44 pt, right above the tab bar). Layout for AX sizes is a "
            + "design decision (#188, \"Layout bei Bedienungshilfen-Schriftgrößen\"). The date caption above the day title wraps at "
            + "accessibility sizes (`PageTitleLabel`), so it needs no entry; its weekday changes every day."),
        Entry(auditType: .textClipped, labels: [""], elementType: .textField, screens: textFieldScreens, reason:
            "Text fields (shopping input, search field, barcode number field, link and quantity fields of the recipe sheets) report their "
            + "placeholder as clipped; the field itself is a single line with a fixed pill height. Only the screens that show such a field "
            + "(`textFieldScreens`) are covered, so a clipped field on any other screen stays visible. Layout for AX sizes: #188."),

        // MARK: Friends (#427)
        Entry(auditType: .contrast, labels: ["Abbrechen", "Sichern", "Anlegen", "Übernehmen"], screens: friendSheetScreens, reason:
            "The buttons of the navigation bar of the three friends sheets (\"Abbrechen\" and \"Sichern\", \"Anlegen\" or \"Übernehmen\"): "
            + "\"Contrast failed\" in 4 of 4 repetitions at the default size (collect run 48947105098 of 2026-12-12, the sheets at full height, "
            + "so the glass is not the background of a half sheet). The same `Button` in a `ToolbarItem` as on the sheets of the reading plan and the "
            + "picker sheets above (entry for the buttons on Liquid Glass): text the system draws on the glass of the bar, no colour of our own to "
            + "change (#188, \"Schrift auf Liquid Glass\"). The sheets have no other finding of this type."),
        Entry(auditType: .dynamicType, labels: ["Abbrechen", "Sichern", "Anlegen", "Übernehmen", ""], screens: friendSheetScreens, reason:
            "The buttons of the navigation bar of the friends sheets and, in 2 of 4 repetitions, an element without a label on \"Neue Person\": "
            + "\"partially unsupported\" at the default size in 4 of 4 repetitions for the buttons (collect run 48947105098). They are the "
            + "same `Button(\"Abbrechen\")` in a `ToolbarItem(placement: .cancellationAction)` as on the other sheets (see the entries for the "
            + "recipe screens and the picker sheets above); their text grows in the AX5 run. The unnamed element is reported in 2 of 4 repetitions and "
            + "not in the others, the pattern of the generic one-per-run finding."),
        Entry(auditType: .dynamicType, labels: [
            "Freunde", "Kreis für alle", "Mia Sommer", "Noah Berg", "Lea Hoffmann-Berg", "Geburtstag .*",
            "Der Kreis legt fest, wie oft Tagwerk ans Melden erinnert\\. Du kannst ihn (für jede Person )?später ändern\\.",
        ], screens: ["Personen übernehmen", "Neue Person"], reason:
            "The labelled rows and footers of the import sheet and of the sheet \"Neue Person\" (the circle picker with its value \"Freunde\", the "
            + "names of the people, the footer): the audit reports \"partially unsupported\" for one or two of them per run, in 1 to 2 of 4 "
            + "repetitions each (collect run 48947105098), never the same one in every repetition; the same generic finding as for the other "
            + "footers and picker rows above. All texts use text styles (`.body`, `.subheadline`, footers in the system style) and grow in the AX5 run."),
        Entry(auditType: .dynamicType, labels: ["(Getroffen|Telefoniert|Geschrieben) · .*"], screens: ["Person"], reason:
            "The entries of the history on the page of a person (a `Text` in a stack with the text style `.body`, combined to one element per "
            + "entry): \"partially unsupported\" for one entry in 1 of 4 repetitions (\"Geschrieben · Mo. 9. Nov.\", collect run 48954033793 of "
            + "2026-12-12), never in the others and never the same entry twice; the generic one-per-run finding of the rows and footers above. "
            + "The text grows in the AX5 run of the page."),
        Entry(auditType: .dynamicType, labels: ["\\d+ weitere zeigen", "1 weitere zeigen"], screens: ["Freunde"], reason:
            "The button \"1 weitere zeigen\" under \"Jetzt melden\" (plain `Text` in a `Button` in a list row, text style `.body`): \"partially "
            + "unsupported\" in 4 of 4 repetitions at the default size (collect run 48947105098); the same finding as for the button rows and "
            + "section headers of the picker sheets above, and the AX5 run of the list checks that the text grows and wraps."),
        Entry(auditType: .textClipped, labels: ["Jonas Weber", "Neue Person", "\\d+ Personen? übernehmen"], screens: friendSheetScreens, reason:
            "The title of the navigation bar of the three sheets (a `UILabel` of the system): \"may be clipped\" in 4 of 4 repetitions at the "
            + "default size (collect run 48947105098), the same finding as for the title of the start sheet of the reading plan above. The "
            + "titles are short (\"Jonas Weber\", \"Neue Person\") and drawn by the system bar; no frame of the app cuts them off."),
        Entry(auditType: .textClipped, labels: ["Der Kreis legt fest, wie oft Tagwerk ans Melden erinnert\\. Du kannst ihn später ändern\\."],
              screens: withLargeText(["Neue Person"]), reason:
            "The footer of the circle picker of \"Neue Person\": a plain `Text` in a `Section` footer without a line limit, in a form that grows with the "
            + "text size; \"may be clipped\" in 4 of 4 repetitions at the default size (collect run 48947105098), the same finding as for the footers of "
            + "the backup and reminder pages above. In the AX5 run the same finding appears in 4 of 4 repetitions (collect run 48958902951); the footer is a "
            + "system footer that wraps and is not cut off by a frame of the app."),
        Entry(auditType: .dynamicType, labels: ["Freunde", "Freunde hinzufügen"], screens: ["Aufgaben"], reason:
            "The title and the subtitle of the row \"Freunde\" at the head of \"Aufgaben\" (without friends: \"Freunde hinzufügen\"): \"partially "
            + "unsupported\" in 4 of 4 repetitions at the default size (collect run 48949330838 of 2026-12-12), for no other entry row. The row is "
            + "built like its neighbours (`entryLabel`, text styles `.body` and `.subheadline`); it carries its own accessibility label and value "
            + "(the spoken count \"4 Personen warten\"), which is the one difference, and the audit reports its inner texts as separate nodes. "
            + "The texts grow in the AX5 run of \"Aufgaben\"."),
        Entry(auditType: .dynamicType, labels: ["Eine Person, die pausiert ist, erscheint nicht in der Liste „Jetzt melden“ und nicht im Tagesstart\\."],
              screens: ["Person"], reason:
            "The footer of the reminder section (task, \"Später\", pause) on the page of a person (a plain `Text` in a `Section` footer in the system "
            + "style): \"partially unsupported\" in 4 of 4 repetitions at the default size (collect run 49006208740 of 2026-12-12). The same "
            + "generic finding as for the footers of the sheets above; the AX5 run of the page checks that the footer wraps. The one finding "
            + "without an element of the page is accepted in `acceptsFindingWithoutElement`."),
        Entry(auditType: .dynamicType, labels: [
            "Abschließen", "Legt „Bei .* melden“ für heute in deine Aufgaben\\. .*", "\\d+ weitere warten in „Freunde“\\.", "1 weitere wartet in „Freunde“\\.",
            "Als Aufgabe übernehmen", "Später", "JW", "Jonas Weber", "Zuletzt gesehen vor .*", "1",
        ], screens: ["Tagesstart (Freunde)"], reason:
            "The start sheet with the suggestion \"Heute melden bei\": the audit reports \"partially unsupported\" for the confirmation button "
            + "of the bar and the footer of the section in 4 of 4 repetitions, and for the row (initials, name, history line), the two buttons, the "
            + "second footer line and the number of the gratitude list in 3 of 4 repetitions each (collect run 49006208740 of 2026-12-12). All texts use text styles (`.body`, `.subheadline`, `.footnote`; the buttons are bordered `Button`s "
            + "with a `Text` label), and the row is the one of the list \"Freunde\", which passes there. The same generic finding as for the "
            + "other rows, buttons and footers above; the AX5 run of the sheet (`FriendsMorningLargeTextUITests`) checks that the texts grow."),
        Entry(auditType: .textClipped, labels: ["alle \\d+ Wochen", "jede Woche", "alle \\d+ Tage", "jeden Tag"], screens: withLargeText(["Einstellungen › Freunde"]), reason:
            "The value of the three circle pickers (the selected period, a `UILabel` the system draws for the menu style of `Picker`): \"may be "
            + "clipped\" in 4 of 4 repetitions at the default size (collect run 48947105098) and at AX5/dark (collect run 48949330838), also with "
            + "the label of the row on one line. The value is a single line the system lays out next to the label."),
        // MARK: Finance (S2b)
        Entry(auditType: .contrast, labels: ["Abbrechen", "Sichern"], screens: financeSheetScreens, reason:
            "The buttons of the navigation bar of the two finance sheets (account sheet, \"Stände eintragen\"): \"Contrast failed\" in 4 of 4 "
            + "repetitions at the default size (collect run 49066158536 of 2026-12-13, 4 iterations). The same `Button` in a `ToolbarItem` as on "
            + "the friends sheets, the sheets of the reading plan and the picker sheets above: text the system draws on the glass of the bar, no "
            + "colour of our own to change (#188, \"Schrift auf Liquid Glass\"). The sheets have no other finding of this type."),
        Entry(auditType: .dynamicType, labels: ["Abbrechen", "Sichern", "", "-"], screens: financeSheetScreens, reason:
            "The buttons of the navigation bar of the two finance sheets: \"partially unsupported\" in 4 of 4 repetitions (collect run "
            + "49066158536); the same `Button` in a `ToolbarItem` as on the friends sheets (see the entries above), its text grows in the AX5 "
            + "run. The unnamed elements (\"\" and \"-\", each in 1 of 4 repetitions, never both) are the generic one-per-run finding without an "
            + "element that the entries above record for the other sheets."),
        Entry(auditType: .textClipped, labels: ["Neues Konto", "Stände eintragen"], screens: financeScreens, reason:
            "The title of the navigation bar of the two sheets (a `UILabel` of the system, \"Neues Konto\", \"Stände eintragen\"): \"may be "
            + "clipped\" in 4 of 4 repetitions at the default size (collect run 49066158536), like the titles of the friends sheets above. On "
            + "\"Übersicht\" the same text is the row \"Stände eintragen\" (a `Label` in a `Button` in a list row, a single line of 167 pt "
            + "on a 402 pt screen, text style `.body`): reported in 4 of 4 repetitions although nothing cuts it off; at AX5 the row wraps."),
        Entry(auditType: .dynamicType, labels: [
            "Konto hinzufügen", "Spanne der Schätzung", "Verschlüsselung der Sicherung",
        ], screens: ["Finanzen › Übersicht", "Einstellungen › Finanzen"], reason:
            "The button row \"Konto hinzufügen\" of the overview (a `Label` in a `Button` in a list row) and the two labelled rows of the settings "
            + "page (\"Spanne der Schätzung\": a `LabeledContent` in a `Stepper`; \"Verschlüsselung der Sicherung\": a `LabeledContent` in a "
            + "`NavigationLink`): \"partially unsupported\" in 4 of 4 repetitions at the default size (collect run 49066158536). All three use "
            + "text styles; same finding as for the button rows and the labelled rows of the friends and backup pages above."),
        Entry(auditType: .dynamicType, labels: [
            "Art", "Girokonto", "Zählt als liquide", "Datum", "Verlauf", "Wische über einen Stand, um ihn zu löschen\\.",
            "\\d+\\. [A-Za-zäöü]+ \\d{4}", "[\\d.]+,\\d\\d.€", "Stand vom .*",
            "(?s)Optional\\. Der Stand gilt für heute; .*", "(?s)Leere Felder bleiben beim letzten Stand\\. .*",
        ], screens: financeSheetScreens + ["Finanzen › Verlauf"], reason:
            "The labelled rows, footers and history rows of the two sheets and the history (picker \"Art\" with its value, the switch, the date "
            + "picker, the section header and footer, a row with its date and amount): \"partially unsupported\" for one to five of them per "
            + "run, in 1 of 4 repetitions each, except the footers (\"Leere Felder …\" 4 of 4, \"Optional. …\" 3 of 4); never the same one in "
            + "every repetition (collect run 49066158536). The generic finding of the labelled rows and footers above; every text uses a text "
            + "style and grows in the AX5 run."),
        Entry(auditType: .textClipped, labels: ["(?s)Optional\\. Der Stand gilt für heute; .*"], screens: ["Finanzen › Konto-Blatt"], reason:
            "The footer of the first balance on the account sheet: a plain `Text` in a `Section` footer without a line limit, in a form that "
            + "grows with the text size; \"may be clipped\" in 3 of 4 repetitions at the default size (collect run 49066158536), the same "
            + "finding as for the footers of the backup and friends pages above. The footer wraps and no frame of the app cuts it off."),

        // MARK: Recipe screens and settings (G1, G2)
        Entry(auditType: .contrast, labels: [
            "Das Rezept wird als Notiz im Ordner „Rezepte“ gespeichert\\. .*",
            "Portionen", "Schon auf der Liste · \\d+",
            "(?s)Notizen liegen nur auf diesem iPhone\\..*", "(?s)Sendet auf dein Tippen die Namen .*",
            "(?s)„Rezept hinzufügen“ sendet .*", "Vorrat & Konserven", "\\d+ h \\d+ min", "Zubereitung",
            "Nährwerte", "Apple Health",
            "(?s)(Zum Schätzen sendet|Ein Teil der Aktivitätsenergie|Ballaststoffe und Zucker sind immer dabei).*",
            "Die drei Schnellknöpfe im Tab .*", "\\d+ von \\d+ Artikeln · .*", "(?s)Portionen: \\d+\\nZutaten.*", "wird mit ChatGPT gelesen",
            "Rezepte", "Schätzung", "Anzeige", "In Planen anzeigen", "(?s)(Gesendet wird|Nicht gesendet werden|Um ein Rezept zu lesen).*",
            "(?s)„In Planen anzeigen“ zeigt .*", "Einkaufsliste jetzt auf (Englisch|Deutsch)",
        ], screens: recipeScreens + recipeScreensLargeText, reason: "Footers, values and previews in the secondary text tone on the "
            + "grouped background of a form or list; the last footer or row of a settings page also lies behind the tab bar (\"Sendet auf dein Tippen …\", "
            + "\"„Rezept hinzufügen“ sendet …\", \"Notizen liegen nur auf diesem iPhone …\", \"Ein Teil der Aktivitätsenergie …\", \"Apple Health\"), "
            + "and the rows of the translation preview sheet are reported like the other texts of that sheet (\"\\d+ von \\d+ Artikeln\"). "
            + "Strand K cut the findings of this group from 168 to 102 (three repetitions each). Decision D1 (2026-11-25) then moved the plain "
            + "`Text` of the section headers and footers of these pages from the system grey to `secondaryText`; the patterns that a collect run "
            + "on the code before the change reported and two runs after it did not report were struck (most headers of the recipe input and result "
            + "pages, the language, voice and capture settings, and the footers in the middle of the pages: 34 findings before, 6 per run after). The value "
            + "of `secondaryText` stays (D2)."
            + " Patterns that no finding matched in either measurement stay: the evening runs of the measurement are incomplete (one of three failed "
            + "each time) and earlier runs reported them; only patterns that were reported in every repetition before and in none after were struck."),
        Entry(auditType: .contrast, labels: ["Milk", "Milch"], screens: ["Einkaufsliste › Übersetzung", "AX5/dark Einkaufsliste › Übersetzung"], reason:
            "Names in the rows of the translation preview: primary text and `secondaryText` of the second line inside a row button on the grouped "
            + "background of a half-height sheet; the audit reports \"failed\" or \"nearly passed\" depending on the text size (12 findings before "
            + "and after strand K, in every repetition). The ingredient rows of the recipe result, which looked the same, pass since strand K; "
            + "these rows sit in a button, whose tint the audit may measure instead of the row background. Open (#188)."),
        Entry(auditType: .contrast, labels: [
            "Tag und Fokus",
            "250 ml, im Hintergrund", "Notizen und Gewohnheiten", "Einkaufsliste", "Termine, Blöcke, Deadlines; nur entsperrt",
            "Freier Fokus-Timer, im Hintergrund", "Brain Dump mit laufendem Diktat", "Hakt eine Gewohnheit für heute ab",
            "auch: „Fokus beenden in Tagwerk“", "(?s)Erkennt Siri einen Satz nicht.*",
        ], screens: siriScreens, reason: "Section headers, footers and the effect line of each phrase on the page \"Siri & Kurzbefehle\", in `secondaryText` "
            + "on the grouped background. Same group as the grey texts above; 36 findings before, 13 after strand K (three repetitions "
            + "each). Decision D1 (2026-11-25) moved the plain headers and footers of the page to `secondaryText`; \"Alle Sätze stehen dort bereit …\", "
            + "\"Erfassen\" and \"Einkauf\" were reported on the code before and in none of two runs after the change and are struck. What remains is "
            + "the last header \"Tag und Fokus\" at the lower edge of the page, behind the tab bar."
            + " Patterns that no finding matched in either measurement stay: the evening runs of the measurement are incomplete (one of three failed "
            + "each time) and earlier runs reported them; only patterns that were reported in every repetition before and in none after were struck."),
        Entry(auditType: .textClipped, labels: ["Repository suchen", "Projekt suchen", "Einstellungen durchsuchen"], screens: withLargeText(["Neue Aufgabe › Repository wählen", "Neue Aufgabe › Projekte", "Einstellungen › Suche"]), reason: "The system search field (`UISearchBarTextField`) of the picker sheets and of the settings search in the largest text size: the audit "
            + "reports its prompt as possibly clipped at larger Dynamic Type sizes (run of 2026-11-25). The field is drawn by the system "
            + "(`.searchable`) and wraps nothing itself; the folder list of the notes reports the same finding for its search field (see "
            + "`acceptsFindingWithoutElement`), here with the element."),
        Entry(auditType: .dynamicType, labels: [
            "Abbrechen", "Fertig", "Zuletzt verwendet", "Alle Repositories \\(.*\\)", "Verknüpft mit .*", "Weitere Projekte \\(.*\\)", "Alle Projekte \\(.*\\)",
        ], screens: ["Neue Aufgabe › Repository wählen", "Neue Aufgabe › Projekte", "Rat des Tages (Vorderseite)", "Rat des Tages (Rückseite)"], reason:
            "The navigation bar buttons \"Abbrechen\" and \"Fertig\" (also \"Fertig\" of the sheet of the daily advice, collect run of 2026-12-06: the same `Button(\"Fertig\")` in a `ToolbarItem`) and the section headers of the picker sheets of a GitHub issue: the audit reports a partial lack "
            + "of Dynamic Type support at the default size, for one of them per run (runs of 2026-11-25: \"Abbrechen\", \"Weitere Projekte (2)\", \"Fertig\"); "
            + "in the AX5 run of the same sheets every text grows and passes. The button is the same `Button(\"Abbrechen\")` in a "
            + "`ToolbarItem(placement: .cancellationAction)` as on the other sheets (see the entry for the recipe screens above), the headers are "
            + "plain `Text` with a text style in a `Section` header."),
        // MARK: Reading plan sheets (#239)
        Entry(auditType: .contrast, labels: [
            "Buch", "Stelle", "Leseplan", "Pensum", "Ergebnis", "Lesetage: .*", "Geht nie an ChatGPT\\.", "Sitzung starten · .*", "Stelle frei eingeben",
        ], screens: readingPlanSheetScreens, reason: "Section headers and footers (`Section` with a `Text` header, system style) and the prominent button at the foot of the "
            + "start sheet and of the setup sheet of a reading plan, reported \"nearly passed\" in the default size and the AX5/dark run (collect run 48376197320 "
            + "of 2026-12-09, one iteration; the same texts of the notes overview are accepted by the entry of the secondary texts). The headers "
            + "are the system's grey on the grouped background; the sheets set no colour of their own for them. The sheet \"Bible Study starten\" "
            + "existed before the plan; the audit had not looked at it until the plan added its card."),
        Entry(auditType: .dynamicType, labels: [
            "Abbrechen", "Anlegen", "Beginn", "Lesetage: .*", "Geht nie an ChatGPT\\.", "Heute nicht", "Stelle", "Von", "Bis", "\\d+,\\d+",
            "Leseplan · Abschnitt \\d+ von \\d+",
        ], screens: ["Bible Study › Leseplan anlegen", "Bible Study starten (Leseplan)"], reason: "Navigation bar buttons, section headers, footers, "
            + "the labels of the wheel rows and the plan card of the two sheets in the default size: the audit reports a partial lack of Dynamic "
            + "Type support (collect run 48376197320). Every one of these is a `Text` or `Button` with a text style (`.font(.subheadline)`, "
            + "`.footnote`, `.title3`) and no fixed size; in the AX5 run of the same sheets (`BibleReadingPlanLargeTextUITests`) all of them grow and "
            + "wrap, which is the proof that the text is scalable. Same group as the entry for the picker sheets of a GitHub issue above."),
        Entry(auditType: .textClipped, labels: ["\\d+ Lesetage? im Rückstand · Ende voraussichtlich .*", "Bible Study starten"],
              screens: withLargeText(["Bible Study starten (Leseplan)"]), reason: "The status line of the plan card (a `Text` in `.footnote` without a "
            + "line limit, in a `Button` whose accessibility element is the whole card) and the title of the navigation bar of the start sheet (a "
            + "`UILabel` of the system): the audit reports both as possibly clipped at larger sizes in the default size and in AX5/dark, with the "
            + "sheet at its large detent (collect run 48376197320). The card has no fixed height (`frame(minHeight:)` only) and the "
            + "title is drawn by the system, so no frame of the app cuts either text off; the AX5 run reports the same two findings with the sheet at its large detent."),
        Entry(auditType: .textClipped, labels: ["Tagwerk-Kurzbefehle"], screens: siriScreens, reason: "The `ShortcutsLink` is a system control; its "
            + "label \"Tagwerk-Kurzbefehle\" is drawn by the system, and the audit reports it as possibly clipped (default size and AX5). The control "
            + "is not part of the app's own layout and cannot be given a line limit or another style (#188 SI2b)."),
        Entry(auditType: .contrast, labels: [
            "Verwerfen", "Rezept holen", "Zutaten holen", "Zutaten auf die Einkaufsliste", "Nur als Rezept speichern", "Zurücksetzen", "Probe hören", "Übernehmen", "Demo Linsensuppe",
        ], screens: recipeScreens + recipeScreensLargeText, reason: "What the accent colour did not fix: \"Rezept holen\", \"Zutaten holen\", \"Zutaten auf die Einkaufsliste\" and \"Nur als Rezept speichern\" are dimmed by the system "
            + "while the text field is empty (gewollt schwach), \"Verwerfen\" and \"Übernehmen\" sit in the navigation bar, whose Liquid Glass "
            + "background lets the list scroll behind it, and \"Zurücksetzen\" and \"Probe hören\" are list buttons in the accent colour on a "
            + "grouped row. The system draws the background; no own colour to change without replacing the system style (#188). All other "
            + "accent texts of these screens pass since strand K (72 findings before, 36 after, three repetitions each)."),

        Entry(auditType: .dynamicType, labels: [
            "Abbrechen", "Verwerfen", "Die Kategorien kommen aus deiner Einkaufsliste\\.", "Beides legt auf Wunsch eine Notiz im Ordner „Rezepte“ an\\.", "Das Rezept wird als Notiz im Ordner „Rezepte“ gespeichert\\. .*",
            "\\d\\. .*", "Vorlesen", "Eiweiß-Ziel", "(?s)Sendet auf dein Tippen die Namen .*", "Rezepte mit ChatGPT lesen und übersetzen", "ChatGPT",
            "(?s)Notizen liegen nur auf diesem iPhone\\..*", "Stimme", "Sprachchat-Antwort", "Einkaufsliste",
            "Stimme (Deutsch|English)", "Tempo", "Mikrofon, Sprachpakete, Stimmen, Tempo und Sprechmodus\\.", "Übernehmen",
            "Rezept holen", "Zutaten auf die Einkaufsliste", "Nur als Rezept speichern",
        ], screens: recipeScreens, reason: "Navigation bar buttons, form rows, footers, steps and the buttons that end the recipe input (EK3b) use text "
            + "styles; the audit still reports a partial lack of support, for the last button of the input on each of the two input screens "
            + "(a text style with `fontWeight(.semibold)`, as before EK3b; the allowlist names the buttons because the audit picks one of them). "
            + "In the AX5 run of the same screens (`AccessibilityAuditRecipesLargeTextUITests`) every one of these texts grows and wraps."),
        Entry(auditType: .dynamicType, labels: [
            "Rezept für", "Ich koche für", "\\d+", "\\d+ Artikel hinzufügen",
        ], screens: ["Zutaten (Rezept)"], reason: "The servings steppers of the ingredient sheet (`ValueStepper`: a list row of a title and "
            + "its value in text styles) and its add button (a text style with `fontWeight(.semibold)`, like the last buttons of the recipe "
            + "input above). Reported \"partially unsupported\" once, for \"Ich koche für\", its value \"4\" and \"5 Artikel hinzufügen\" "
            + "(frames 99 x 20, 11 x 20 and 370 x 50 pt), in the first attempt of UI shard 4 of run 48541202332 at a host load of 150 to 300, "
            + "after an audit pass of the same launch had timed out; the retry of the test passed, and so did the shards of the runs before "
            + "it on the same view code. The behaviour the entries above record for rows of lists. In the AX5 run of the sheet these texts grow."),
        Entry(auditType: .textClipped, labels: [
            "Rezept mit ChatGPT anlegen", "Neues Rezept", "Demo Linsensuppe", "Andere Notiz wählen …", "Füge die Zutatenliste oder das ganze Rezept ein\\. .*",
            "(?s)(Um ein Rezept zu lesen|Gesendet wird|Nicht gesendet werden|Nur auf dein Tippen|Wenn du zu einem Vorschlag etwas zurückschreibst|Eine Notiz mit den Abschnitten|Die gewählte Liste erscheint|Portionen: \\d+\\nZutaten).*",
            "Du kannst das in den Einstellungen unter „Einkaufsliste“ widerrufen\\.", "Mikrofon in Gesprächen",
            "Beides legt auf Wunsch eine Notiz im Ordner „Rezepte“ an\\.",
            "Rezepte mit ChatGPT lesen und übersetzen", "Mit ChatGPT sortieren und übersetzen", "(?s)Sendet auf dein Tippen die Namen .*",
            "Einkaufsliste jetzt auf (Englisch|Deutsch)", "Neue Artikel kommen auf (Englisch|Deutsch)\\. .*", "Mit ChatGPT übersetzen", "Übersetzung",
            "\\d+ von \\d+ Artikeln · .*", "(?s)Mengen bleiben, wie sie sind\\..*", "Verwerfen", "Übernehmen",
        ], screens: recipeScreens + recipeScreensLargeText, reason: "The audit warns that these texts \"may be clipped at larger Dynamic Type sizes\". "
            + "Checked on the AX5 screenshots of these screens: headings, buttons, notes and footers wrap completely, some run past the lower edge "
            + "of the scroll view (the audit counts that as clipped). The navigation title of the recipe input was \"Rezept mit ChatGPT anlegen\" and "
            + "was truncated by the system bar; it is \"Rezept anlegen\" now (owner decision D6) and the finding is gone (2 of 2 repetitions "
            + "before, 0 of 2 after, screen \"Rezept anlegen (Eingabe)\"). The pattern stays for the button of the same name in the list of "
            + "\"Rezepte\" (default size and AX5/dark)."),

        // MARK: Data backup pages (DS1, DS3, DS4)
        Entry(auditType: .contrast, labels: [
            "(?s)Gilt für „Jetzt sichern“.*", "Was wird gesichert\\?", "Anmeldung bei ChatGPT und GitHub", "Zugriff auf Kalender, Erinnerungen und Health",
            "Zwischenspeicher \\(GitHub, Vorschläge der Planung\\)",
        ], screens: backupScreens, reason:
            "What is left of the backup pages after decision D1 (2026-11-25): the section headers and footers are in `secondaryText` now (they were "
            + "in the system grey, which the user had accepted; strand K had already darkened the same grey everywhere else). Measured with "
            + "`--collect-all` on `BackupUITests`, two runs each: 30 findings in 15 patterns on the code before the change, 8 findings in the 4 "
            + "patterns listed here after it. They are rows and the last footer at the lower edge of the pages, which lie under the Liquid Glass of the "
            + "tab bar, whose background the system draws and lets the list scroll behind it (same group as \"Schrift auf Liquid Glass\" above). "
            + "Added on 2026-12-12: the new line \"Warte-Vermerke mit Person und Notiz\" in \"Gesichert\" lengthens the page by one row, so the row "
            + "\"Zwischenspeicher …\" of \"Nicht gesichert\" moved from above the tab bar onto its edge (frame y 751 to 823 pt on a 874 pt screen, "
            + "the bar starts at 791 pt: 40 of 72 pt are visible, so the geometric rule for elements under a bar does not apply; CI run 48991082875, "
            + "1 of 1). Same cause and same kind of row as the other patterns of this entry; a fix in the layout would only move the edge to the next row."),
        Entry(auditType: .dynamicType, labels: [
            "An dieses Gerät gebunden", "(?s)Gilt für „Jetzt sichern“.*", "Noch keine Sicherheitskopien\\.", "(?s)Kein Sicherungsordner gewählt\\. .*",
        ], screens: backupScreens, reason:
            "Headers, footers and the empty-state row of the backup pages use text styles (`footnote`, body) that scale; the audit still reports "
            + "a partial lack of support, as it does for the footers of the recipe screens above. Not measured at AX5 for these pages: "
            + "device test list (Dynamic Type at the largest size on all four pages)."),
        Entry(auditType: .textClipped, labels: [
            "(?s)Gilt für „Jetzt sichern“.*", "(?s)Vor jedem Wiederherstellen legt Tagwerk .*", "(?s)Kein Sicherungsordner gewählt\\. .*",
        ], screens: backupScreens, reason:
            "The audit warns that these texts \"may be clipped at larger Dynamic Type sizes\": a long footer of the password page and the header and "
            + "footer of the list of safety copies, plain `Text` in a `Section` without a line limit, so they wrap. Not measured at AX5 for these "
            + "pages: device test list (Dynamic Type at the largest size on all four pages)."),

        // MARK: Default reminders (KE3b)
        Entry(auditType: .dynamicType, labels: [
            "Gilt für alles ohne eigene Erinnerungen\\. Kalendertermine bekommen die Liste einmal; Zeitblöcke beim Einplanen in Tagwerk\\.",
            "(?s)Antippen setzt oder entfernt eine Erinnerung\\..*", "Eigene …",
        ], screens: reminderDefaultsScreens, reason:
            "The two footers and the row \"Eigene …\" of the pages \"Standard-Erinnerungen\" and \"Zeitblöcke\" are plain `Text` in a `Section` footer "
            + "and a `NavigationLink` label, both with text styles that scale; the audit still reports a partial lack of Dynamic Type support, as it "
            + "does for the footers of the backup and recipe pages above. First run "
            + "of this audit (2026-12-03, two repetitions, `ReminderDefaultsUITests.testAuditReminderDefaults`): these three patterns were the only "
            + "Dynamic Type findings of the two pages. The AX5 run of the same pages (`ReminderDefaultsLargeTextUITests`) audits clipping and contrast."),
        Entry(auditType: .textClipped, labels: [
            "Gilt für alles ohne eigene Erinnerungen\\. Kalendertermine bekommen die Liste einmal; Zeitblöcke beim Einplanen in Tagwerk\\.",
            "(?s)Antippen setzt oder entfernt eine Erinnerung\\..*",
        ], screens: reminderDefaultsScreens, reason:
            "The audit warns that the two footers \"may be clipped at larger Dynamic Type sizes\": plain `Text` in a `Section` footer without a "
            + "line limit, so they wrap, as the long footers of the backup pages above. First run of this audit (2026-12-03, two repetitions): "
            + "only these two footers were reported; the AX5 run of the same pages (`ReminderDefaultsLargeTextUITests`) checks them at the "
            + "largest size."),

        // MARK: Barcode scan sheet (#319)
        Entry(auditType: .contrast, labels: ["Suchen", "Erneut scannen", "Selbst anlegen"],
              screens: ["AX5/dark Strichcode (Nummer eingeben)", "AX5/dark Strichcode (nicht gefunden)"], reason:
            "Button rows of the scan sheet in the accent tone on the grouped background, at AX5 in dark mode (\"Suchen\" of the digit entry, \"Erneut scannen\" and "
            + "\"Selbst anlegen\" of the result): reported as \"nearly passed\" in 2 of 2 repetitions of a collect run on 2026-11-25, in no run at the default size. "
            + "Same cause as the accent buttons of the other forms: the dark `AccentColor` stays as it is (decision D5, 2026-11-25). Headers and "
            + "footers of the sheet are in `secondaryText` (D1) and were reported before that change, not after."),
        Entry(auditType: .dynamicType, labels: ["Abbrechen", "Beim Anlegen wird der Strichcode mit dem Lebensmittel gespeichert\\."],
              screens: ["Strichcode (Nummer eingeben)", "Strichcode (nicht gefunden)"], reason:
            "The cancel button of the navigation bar (system control) and the footer of the result form, plain `Text` styles; the audit reports a "
            + "partial lack of Dynamic Type support at the default size in 2 of 2 repetitions of a collect run on 2026-11-25, the same finding as for "
            + "\"Abbrechen\" and the footers of the recipe screens above. At AX5 the sheet is audited for clipping and contrast, and both texts grow and wrap."),

        // Page "Erinnerungen" of the detail sheet of an event or time block (plan kalender-erinnerungen, task A2).
        Entry(auditType: .dynamicType, labels: ["Eigene …", "Antippen setzt oder entfernt\\. iOS meldet diese Hinweise selbst.*"],
              screens: ["Termin › Erinnerungen"], reason:
            "The row \"Eigene …\" (a plain `Text` in a `NavigationLink`, the same row as on the other selection pages) and the footer of the selection "
            + "list (plain `Text` in `.footnote`, no fixed frame, no line limit) report a partial lack of Dynamic Type support at the default size "
            + "(run of 2026-12-03, all repetitions of the run, with the page at full sheet height): the same finding as for the footers of the "
            + "barcode and recipe screens above. At AX5 the page is audited for clipping and contrast; both texts grow and wrap there."),
        Entry(auditType: .dynamicType, labels: ["Eigene …", "Keine"], screens: ["Termin › Erinnerungen (schreibgeschützt)"], reason:
            "The same page for an event of a read-only calendar (plan kalender-erinnerungen, task C3). \"Eigene …\" is the row of the selection list "
            + "of the Tagwerk notifications (a plain `Text` in a `NavigationLink`, the same row as on the other selection pages and the entry "
            + "above). \"Keine\" is the read-only list of the calendar alarms, a plain `Text` in `.secondaryText` without a fixed frame or line "
            + "limit. Both report the generic partial lack of Dynamic Type support at the default size (run of 2026-12-04 and its retry, "
            + "page at full sheet height). At AX5 the page is audited for clipping and contrast, and nothing is reported there."),
        Entry(auditType: .textClipped, labels: ["Antippen setzt oder entfernt\\. iOS meldet diese Hinweise selbst.*"],
              screens: ["Termin › Erinnerungen", "AX5/dark Termin › Erinnerungen"], reason:
            "The footer of the selection list at the end of the page (three to five lines in `.footnote`, frame 370 × 62 pt at the default size): "
            + "reported \"may be clipped at larger Dynamic Type sizes\" at the default size and at AX5 (run of 2026-12-03). The footer is a "
            + "plain `Text` without a fixed frame or line limit in a list that grows with the text size, and nothing of it is cut in the "
            + "screenshots of the run; the same mechanism as for the explanation lines under the time section of the project page above. "
            + "Stays on the device test list (large text)."),
        Entry(auditType: .dynamicType, labels: ["Eigene …", "Kommen als Mitteilung von Tagwerk\\. Ruhezeiten und Fokus-Filter gelten\\."],
              screens: ["Deadline › Erinnerungen"], reason:
            "The same page for the detail sheet of a deadline event (plan kalender-erinnerungen, task A4), which replaces the sheet "
            + "\"Erinnerungen\" of a deadline. \"Eigene …\" is the row of the selection list of the Tagwerk notifications (a plain `Text` in a "
            + "`NavigationLink`, the same row as on the entries above) and the footer under that list is a plain `Text` in `.footnote` without a "
            + "fixed frame or line limit. Both report the generic partial lack of Dynamic Type support at the default size (run of 2026-12-05, "
            + "both attempts, page at full sheet height), as the footers and rows of the entries above. At AX5 the page is audited for clipping "
            + "and contrast, and nothing is reported there."),

        // MARK: Hit area
        Entry(auditType: .hitRegion, labels: ["Eingabe löschen"], screens: ["Suche"], reason:
            "The clear button of the search field (`SearchSheet`) has a 44 × 44 pt frame around its 17 pt glyph, but the audit still "
            + "reports its hit region on \"Suche\" (3 of 3 repetitions of the collect run on 2026-11-25, after the frame was added). Why the "
            + "audit measures less than the frame is not known; the button sits inside the 44 pt high field. Design question, "
            + "together with the check circle of the lists (#188)."),
    ]

    /// Runs the audit on the open screen and collects every finding that is not on the allowlist and that the confirmation passes confirm.
    ///
    /// A confirmed finding does not stop the test: it is added to `collected` and the test goes on to the next screen, so one run reports
    /// the findings of all screens. `UITestCase` reports them as failures when the test ends (`reportCollectedAuditFindings`), also when
    /// the test stops early. A screen that does not settle is collected the same way, and its audit is skipped (a screen that is still
    /// changing gives findings that depend on the speed of the run). Errors of the audit itself are thrown and stop the test.
    ///
    /// The contrast check runs as a pass of its own. In a combined run (`.all`) the audit also switches the system text size for
    /// the Dynamic Type check, and the elements of the contrast findings can no longer be resolved afterwards: they arrive
    /// as `nil` ("Contrast nearly passed" for a `SwiftUI.AccessibilityNode` without label and frame), which no allowlist entry
    /// can match. Run alone, the same findings come with their elements. The findings are collected in the handler and judged
    /// after the audit, so the slow element queries of the judgement do not run while the audit is still reporting.
    static func audit(_ app: XCUIApplication, screen: String, for auditTypes: XCUIAccessibilityAuditType,
                      file: StaticString = #filePath, line: UInt = #line) throws {
        currentScreen = screen
        // The cost counters belong to this call only: a thrown error must not hand them to the next test.
        defer { stats = Stats() }
        logDefinitionsOnce()
        // The instability of one screen is reported once, however many passes find it.
        var reportedUnstable = false
        func settled() throws -> Bool {
            guard let changing = try UITestCase.unstableElements(of: app) else { return true }
            if collectsFindings {
                recordLine("\(screen) | unstable screen | \(changing)\n")
            } else if !reportedUnstable {
                reportedUnstable = true
                collected.add(CollectedAuditFinding(
                    screen: screen, message: "\(screen): the screen did not settle before the audit; elements that changed last: \(changing)",
                    file: "\(file)", line: Int(line)))
            }
            // In collect mode the audit goes on, so the flaky screens are listed with their findings.
            return collectsFindings
        }
        let passes = auditPasses(for: auditTypes)
        var abandoned = false
        for pass in passes {
            // Before each pass: a screen that is still changing (late loading, layout, an animation) gives findings that
            // depend on the speed of the run. The Dynamic Type pass switches the system text size, so the wait also runs
            // between the passes and after the last one, so that the switch back does not run into the next test step.
            guard try settled() else {
                abandoned = true
                break
            }
            if pass == passes.first { try UITestCase.exportLayout(app, screen: screen) }
            let rejected = try rejectedFindings(app, screen: screen, pass: pass)
            guard !rejected.isEmpty else { continue }
            // Another pass confirms or drops each finding (`AuditConfirmation`; Dynamic Type needs three passes in all, the other
            // types two). A further pass only runs when the earlier ones reported something, so a clean screen costs nothing.
            // A screen that stops settling during a confirmation pass confirms nothing. The findings of the first pass are not dropped
            // for that: they are collected as unconfirmed, with the reason, next to the report of the instability itself.
            let outcomes: [(finding: AuditFinding, outcome: AuditConfirmation.Outcome)]
            do {
                outcomes = try AuditConfirmation.judge(rejected) {
                    // A pass that confirms a finding must not run in the same slow moment that produced it (the audit resizes the text
                    // and reads the layout; on a starved runner that read comes too early), so the next pass waits until the app is quick.
                    UITestCase.waitUntilAppAnswersQuickly(app)
                    guard try settled() else {
                        abandoned = true
                        throw ConfirmationAborted()
                    }
                    return try rejectedFindings(app, screen: screen, pass: pass)
                }
            } catch is ConfirmationAborted {
                for finding in rejected {
                    collected.add(CollectedAuditFinding(
                        screen: screen, message: "Confirmation aborted because the screen stopped settling; reported by the first pass only: \(finding.message)",
                        file: "\(file)", line: Int(line)))
                }
                break
            }
            for (finding, outcome) in outcomes {
                switch outcome {
                case .confirmed:
                    collected.add(CollectedAuditFinding(screen: screen, message: finding.message, file: "\(file)", line: Int(line)))
                case .unconfirmed(let passes):
                    print("Unconfirmed audit finding (reported by \(passes) of \(AuditConfirmation.requiredPasses(for: finding)) required passes): \(finding.message)")
                }
            }
            if abandoned { break }
        }
        if !abandoned { _ = try settled() }
        recordStats(screen: screen)
    }

    /// Splits the audit types of one `audit` call into the passes that run one after the other: contrast, the rest, and element detection last.
    ///
    /// Contrast is separate because it measures pixels and is sensitive to the system bars (see `underSystemBar`). Element detection is
    /// separate because, in a pass together with other checks, it reports "Potentially inaccessible text" without an element (no label,
    /// frame 0 x 0) on a screen that does not change. Measured on "Projekt-Board" (2026-12-06, a settled screen, only the set of types
    /// varied, alternating in one launch): all types but contrast reported it in 23 of 120 passes, element detection with Dynamic Type in
    /// 8 of 120, and element detection alone in none of 120 (and in none of 240 earlier passes of that kind on the same screen). All types
    /// but contrast and Dynamic Type reported it 82 times in 156 audits of the board, so Dynamic Type is not the only check that causes it.
    /// With element detection as a pass of its own after the other checks, 156 audits of the board reported it never.
    /// The probable cause is that the audit changes the text size of the app for its checks of larger text, and element detection
    /// reads the screen in the middle of that re-layout; this is not measured. The board is the screen that changes most with the text
    /// size (the bar of the columns becomes a picker, the cards stack their content).
    ///
    /// The order matters: as a pass of its own before the rest, element detection made the text "may be clipped" finding without an element
    /// on "Projektseite" appear in 3 of 13 real runs of `testAuditProjectProgress` (the old order: 0 of 8), after the rest 0 of 12.
    /// The cause of that is not known either. Types that are the only ones of a call form one pass.
    private static func auditPasses(for auditTypes: XCUIAccessibilityAuditType) -> [XCUIAccessibilityAuditType] {
        var passes: [XCUIAccessibilityAuditType] = []
        var remaining = auditTypes
        if remaining.contains(.contrast) && remaining != .contrast {
            passes.append(.contrast)
            remaining.subtract(.contrast)
        }
        if remaining.contains(.elementDetection) && remaining != .elementDetection {
            remaining.subtract(.elementDetection)
            passes.append(remaining)
            passes.append(.elementDetection)
        } else {
            passes.append(remaining)
        }
        return passes
    }

    /// Thrown by the confirmation pass when the screen stopped settling, so `audit` can report the first-pass findings instead of dropping them.
    private struct ConfirmationAborted: Error {}

    /// The confirmed findings of the current test that are not reported yet; see `AuditFindingCollector`.
    private static var collected = AuditFindingCollector()

    /// Hands the findings collected so far to the caller and starts an empty collection. `UITestCase` calls it when a test ends and
    /// before the next one starts.
    static func takeCollectedFindings() -> AuditFindingCollector {
        defer { collected = AuditFindingCollector() }
        return collected
    }

    /// Runs one audit pass and returns the findings that are not on the allowlist, each with the message that fails the test and a
    /// key that identifies it again in another pass (type, text of the finding and label of the element, not its frame, which moves
    /// with the scroll position).
    private static func rejectedFindings(_ app: XCUIApplication, screen: String, pass: XCUIAccessibilityAuditType) throws
        -> [AuditFinding] {
        var findings: [(issue: XCUIAccessibilityAuditIssue, element: XCUIElement?)] = []
        systemBars = pass.contains(.contrast) ? readSystemBars(of: app) : SystemBars()
        let auditStarted = Date()
        try runAudit(app, for: pass) { issue in
            findings.append((issue, issue.element))
        }
        stats.auditSeconds += Date().timeIntervalSince(auditStarted)
        stats.findings += findings.count
        return findings.filter { !isAccepted($0.issue, element: $0.element) }.map { finding in
            let element = finding.element
            let frame = element?.frame
            let message = "\(screen): \(finding.issue.compactDescription) | \(finding.issue.detailedDescription) | "
                + "label=\(element?.label ?? "-") id=\(element?.identifier ?? "-") frame=\(frame ?? .zero)"
            let clipping = finding.issue.auditType == .textClipped
                ? AuditFinding.ClippingEvidence(description: "\(finding.issue.compactDescription)|\(finding.issue.detailedDescription)",
                                                 frame: frame.flatMap { $0.isEmpty ? nil : $0 })
                : nil
            return AuditFinding(key: "\(finding.issue.auditType.rawValue)|\(finding.issue.compactDescription)|\(element?.label ?? "-")",
                                message: message, isDynamicType: finding.issue.auditType == .dynamicType, clippingEvidence: clipping)
        }
    }


    /// Errors of `performAccessibilityAudit` that say nothing about the screen, only that the runner was too slow:
    /// - the audit did not finish in its (not configurable) time limit: domain "com.apple.xcode.xctest.accessibilityAudit",
    ///   code -56, "Audit failed to complete in time";
    /// - a screenshot the audit needs (contrast, clipping, Dynamic Type) was not delivered in time: "Failed to get screenshot:
    ///   Timed out while requesting screenshot." (run 48206972051 of 2026-12-09, `testAuditCreateRecipe`: the pass hung 92 s at
    ///   a host load above 200, the same screen passed its other passes in under a second). Its domain and code are not
    ///   documented, so it is recognised by its text and both are printed with every retry.
    private static func isAuditTimeout(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == "com.apple.xcode.xctest.accessibilityAudit" && nsError.code == -56 { return true }
        return nsError.localizedDescription.localizedCaseInsensitiveContains("Timed out while requesting screenshot")
    }

    private static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain) \(nsError.code): \(nsError.localizedDescription)"
    }

    /// Runs one audit pass and hands every issue to `collect`. The audit has no timeout setting: on the CI runners (3 cores, 7 GB) it gave
    /// up after about 17 s ("Audit failed to complete in time", runs 47226769500, 47241182247 and 47297406970 of 2026-12-04; the three
    /// attempts of one call took 47 to 53 s together), on a Mac that is not busy the same pass of the same screens takes 2 to 5 s.
    /// Such a call reports nothing about the screen, so it is repeated from scratch, up to three attempts; the issues of an aborted
    /// attempt are dropped, so no finding is lost or counted twice. An attempt starts only when the app answers quickly again
    /// (`UITestCase.waitUntilAppAnswersQuickly`): the audit that ran out of time may still be working in the app, and a second one on
    /// top of it makes both slower (in two of the three runs the runner or the whole simulator hung after the repeated attempts).
    /// A screenshot that timed out inside the audit is handled the same way. Every other error, and a timeout in the last attempt,
    /// still fails the test.
    private static func runAudit(_ app: XCUIApplication, for auditTypes: XCUIAccessibilityAuditType,
                                 attempts: Int = 3, collect: (XCUIAccessibilityAuditIssue) -> Void) throws {
        for attempt in 1...attempts {
            if attempt > 1 { UITestCase.waitUntilAppAnswersQuickly(app) }
            var issues: [XCUIAccessibilityAuditIssue] = []
            let started = Date()
            do {
                try app.performAccessibilityAudit(for: auditTypes) { issue in
                    issues.append(issue)
                    return true
                }
            } catch where isAuditTimeout(error) && attempt < attempts {
                print("Accessibility audit timed out after \(seconds(since: started)) s (attempt \(attempt) of \(attempts), \(describe(auditTypes)), \(UITestCase.hostLoad()), \(describe(error))), running it again")
                continue
            } catch {
                if isAuditTimeout(error) {
                    print("Accessibility audit timed out after \(seconds(since: started)) s (last attempt, \(describe(auditTypes)), \(UITestCase.hostLoad()), \(describe(error)))")
                }
                throw error
            }
            // The margin to the time limit, so a slow runner shows in the log before it turns into a failure.
            let duration = Date().timeIntervalSince(started)
            if duration > slowAuditSeconds {
                print("Slow accessibility audit pass: \(seconds(since: started)) s (\(describe(auditTypes)), \(UITestCase.hostLoad()))")
            } else {
                print("Accessibility audit pass: \(seconds(since: started)) s (\(describe(auditTypes)), \(UITestCase.hostLoad()))")
            }
            issues.forEach(collect)
            return
        }
    }

    /// A pass that takes longer than this is reported in the log (the limit of the audit is about 17 s).
    private static let slowAuditSeconds: TimeInterval = 8

    private static func seconds(since start: Date) -> String { String(format: "%.1f", Date().timeIntervalSince(start)) }

    /// The names of the audit types of one pass for the log, so a slow pass shows which checks it ran (the Dynamic Type and the clipping
    /// check, which resize the text, take longest).
    private static func describe(_ types: XCUIAccessibilityAuditType) -> String {
        let names: [(XCUIAccessibilityAuditType, String)] = [
            (.contrast, "contrast"), (.elementDetection, "elementDetection"), (.hitRegion, "hitRegion"),
            (.sufficientElementDescription, "sufficientElementDescription"), (.dynamicType, "dynamicType"), (.textClipped, "textClipped"),
            (.trait, "trait"),
        ]
        return names.filter { types.contains($0.0) }.map(\.1).joined(separator: "+")
    }

    private static func isAccepted(_ issue: XCUIAccessibilityAuditIssue, element: XCUIElement?) -> Bool {
        let coverage = coverage(of: issue, element: element)
        let accepted = coverage != .none
        // Collect mode lists the findings that the allowlist does not cover yet; nothing fails. With `AUDIT_COLLECT_ALL=1`
        // every finding is listed, the accepted ones with the entry and the pattern that covers them.
        if collectsFindings {
            if !accepted || collectsAll { record(issue, element: element, coverage: coverage) }
            return true
        }
        return accepted
    }

    /// What covers a finding: an entry of the list (index and the first pattern that matched), one of the fixed rules for findings
    /// without an element, or nothing.
    enum Coverage: Equatable {
        case entry(index: Int, pattern: String)
        case elementlessRule
        /// A contrast finding of an element that lies mostly under a system bar (`SystemBarOverlap`); the name of the bar.
        case underSystemBar(String)
        case none
    }

    private static func coverage(of issue: XCUIAccessibilityAuditIssue, element: XCUIElement?) -> Coverage {
        let started = Date()
        defer { stats.matchSeconds += Date().timeIntervalSince(started) }
        guard let element else { return acceptsFindingWithoutElement(issue) ? .elementlessRule : .none }
        // The entries come first, so that the dead-entry report of the collect mode (`noteHit`) stays truthful.
        guard let match = matchingEntry(issue, element: element) else {
            return underSystemBar(issue, element: element).map(Coverage.underSystemBar) ?? .none
        }
        return .entry(index: match.index, pattern: match.pattern)
    }

    // MARK: System bars

    /// The system bars of the open screen, read once before a contrast pass (not in the audit handler, where queries are slow).
    private struct SystemBars {
        var bars: [SystemBarOverlap.Bar] = []
        var screen: CGRect = .zero
        /// The controls and labels of the bars themselves (back button, title, tab items), as `label|frame`. They are never ignored:
        /// their contrast is the contrast of the app against the glass, which is what the audit should measure.
        var ownElements: Set<String> = []
    }
    private static var systemBars = SystemBars()

    private static func elementKey(label: String, frame: CGRect) -> String {
        "\(label)|\(Int(frame.minX.rounded())),\(Int(frame.minY.rounded())),\(Int(frame.width.rounded())),\(Int(frame.height.rounded()))"
    }

    private static func collectOwnElements(of snapshot: XCUIElementSnapshot, into keys: inout Set<String>) {
        keys.insert(elementKey(label: snapshot.label, frame: snapshot.frame))
        for child in snapshot.children { collectOwnElements(of: child, into: &keys) }
    }

    /// Reads the frames of the navigation bars and tab bars of the app (one snapshot each) and the elements inside them.
    private static func readSystemBars(of app: XCUIApplication) -> SystemBars {
        var result = SystemBars()
        result.screen = app.frame
        let queries: [(name: String, query: XCUIElementQuery)] = [("navigation bar", app.navigationBars), ("tab bar", app.tabBars)]
        for (name, query) in queries {
            for bar in query.allElementsBoundByIndex {
                guard let snapshot = try? bar.snapshot(), !snapshot.frame.isEmpty, snapshot.frame.intersects(result.screen) else { continue }
                // A bar that a sheet covers (the tab bar behind a sheet, the navigation bar of the page behind it) is in the tree but not
                // hittable; content of the sheet is not under its glass.
                guard bar.isHittable else {
                    print("System bar of \(currentScreen) skipped, not hittable: \(name) \(snapshot.frame)")
                    continue
                }
                result.bars.append(SystemBarOverlap.Bar(name: name, frame: snapshot.frame))
                collectOwnElements(of: snapshot, into: &result.ownElements)
            }
        }
        // The control row of "Planen" (day, week, month and the arrows) sits on Liquid Glass below the navigation bar. It is no bar in the
        // accessibility tree, but content that the list scrolls under it is measured against its glass as well (list of the day at the
        // "now" position: the lines of the capacity card at y 141 to 155 pt under the glass that reaches to y 166 pt).
        if let navigationBar = result.bars.first(where: { $0.name == "navigation bar" }) {
            // Only controls inside the screen and right below the bar count. The row is the one of "Planen": it is recognised by the
            // arrows of the day, and the segmented control beside them belongs to it.
            func frames(of query: XCUIElementQuery) -> [CGRect] {
                query.allElementsBoundByIndex.compactMap { control in
                    guard let snapshot = try? control.snapshot(), result.screen.contains(snapshot.frame),
                          snapshot.frame.minY >= navigationBar.frame.maxY - 1, snapshot.frame.maxY <= navigationBar.frame.maxY + 80 else { return nil }
                    collectOwnElements(of: snapshot, into: &result.ownElements)
                    return snapshot.frame
                }
            }
            let arrows = frames(of: app.buttons.matching(NSPredicate(format: "label IN %@", ["Vorheriger Tag", "Nächster Tag"])))
            if !arrows.isEmpty {
                let all = arrows + frames(of: app.segmentedControls)
                let row = all.dropFirst().reduce(all[0]) { $0.union($1) }
                result.bars.append(SystemBarOverlap.Bar(name: "control row", frame: CGRect(x: 0, y: navigationBar.frame.maxY, width: result.screen.width,
                                                                                    height: row.maxY - navigationBar.frame.maxY)))
            }
        }
        // The topmost navigation bar starts below the status bar in the accessibility tree (y 62 pt), but its glass reaches the top of
        // the screen. A sheet adds a second navigation bar lower down; that one keeps its frame.
        if let topmost = result.bars.indices.filter({ result.bars[$0].name == "navigation bar" }).min(by: { result.bars[$0].frame.minY < result.bars[$1].frame.minY }) {
            result.bars[topmost] = result.bars[topmost].extendedToTop(of: result.screen)
        }
        print("System bars of \(currentScreen): "
            + (result.bars.isEmpty ? "none" : result.bars.map { "\($0.name) \($0.frame)" }.joined(separator: ", ")) + "; screen \(result.screen)")
        return result
    }

    /// The name of the system bar that a contrast finding is ignored for, or `nil` when the finding stays.
    ///
    /// Reason: when a scroll view moves content under a Liquid Glass bar, the contrast check measures that content against the glass and
    /// not against its own background. In the largest text size the hour grid of "Planen" ends at a different scroll offset from run to
    /// run (`DayGridScreen.scrollToNowOnOpening` aligns to "now" within a window of three seconds that starts at the first measurement
    /// of the grid; when the demo data arrive later, the page keeps the offset of the empty grid, measured on 2026-12-05 with the seeding
    /// delayed by 6 s: now line at 2020 pt instead of 367 pt at AX5), so a different element lands behind a bar each time. Since the same
    /// day the audits that open "Planen" right after the start align the grid first (`alignDayGridToNow`); the rule stays for the pages
    /// of the app that are not aligned. The evening runs of "Planen" place the leftover row at a fixed position (`dragPage(toPlace:atTopBelowNavigationBar:)`);
    /// in 5 runs of each (default size and AX5/dark, 2026-12-06) the rule ignored no finding. In the collect runs of
    /// 2026-12-05 (the four "Planen" audits, fast start, delayed start and delayed start aligned, 2 repetitions each) it ignored no
    /// finding in the 29 audit calls that completed (3 of 32 timed out), so these measurements give no evidence either way. Seen in CI on "AX5/dark Planen": the all-day pill
    /// "Projektwoche" (frame y 32 to 101 pt, navigation bar; it has a solid fill since D4), the headline "4 Termine · 10:00–13:00" of the
    /// collapsed group block (y 811 to 913 pt on a 874 pt screen, tab bar; the rendered block measures 16.5:1 in light and 15.9:1 in dark
    /// mode, `MarkerRenderContrastTests.collapsedBlock_renderedContrast`) and the hour label "09:30" (y 809 to 839 pt, tab bar; CI run
    /// 45749510918). A label entry per element never ends, so the rule is geometric: the finding is ignored when at least half of the
    /// visible height of the element lies in the vertical band of a bar (`SystemBarOverlap`). Every ignored finding is printed with its
    /// frame and the frame of the bar, so it stays visible in the test log.
    ///
    /// Scope: contrast only, and every screen. Content scrolls under a bar on any page, and the effect has nothing to do with the grid; a
    /// rule for the grid screens only would bring the same whack-a-mole to the next list. The rule never covers clipping or any other
    /// type: text that is cut off or too small is a real defect wherever it lies. The elements of the bars themselves are excluded (see
    /// `SystemBars.ownElements`), bars that a sheet covers do not count (not hittable), and an element that is only partly under a bar keeps failing.
    private static func underSystemBar(_ issue: XCUIAccessibilityAuditIssue, element: XCUIElement) -> String? {
        guard issue.auditType == .contrast, !systemBars.bars.isEmpty else { return nil }
        guard let snapshot = try? element.snapshot() else { return nil }
        stats.elementQueries += 1
        guard !systemBars.ownElements.contains(elementKey(label: snapshot.label, frame: snapshot.frame)),
              let bar = SystemBarOverlap.bar(covering: snapshot.frame, in: systemBars.bars, within: systemBars.screen) else { return nil }
        print("Ignored contrast finding under the \(bar.name): \(currentScreen) | label=\(snapshot.label.replacingOccurrences(of: "\n", with: "⏎")) "
            + "frame=\(snapshot.frame) \(bar.name)=\(bar.frame) | \(issue.compactDescription)")
        return bar.name
    }

    /// Findings without an element cannot be matched by label; only the ones named here are accepted, per screen.
    private static func acceptsFindingWithoutElement(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        // Reason: the audit reports one clipped text without an element (frame 0×0) in the note list; nothing on the
        // screen is cut off visually. Stays on the device test list (large text). The recipe folder is a note list with the same
        // system search bar and reports the same single finding for the "UISearchBarTextField".
        // The input of "Rezept mit ChatGPT anlegen" (text field, photos, link) reports two "Potentially inaccessible text" findings
        // (element detection) without an element in this environment, also without the share choice; it reproduces on the code before
        // that change; the element cannot be resolved. Stays on the device test list (VoiceOver).
        if issue.auditType == .elementDetection { return currentScreen == "Rezept anlegen (Eingabe)" }
        // The list markers of the rendered recipe note (see the entry "•" above) arrive without an element in the combined run; only
        // elements of the web view are accepted, and only on the screen of the recipe note.
        if issue.auditType == .hitRegion {
            return ["Rezept-Notiz", "AX5/dark Rezept-Notiz"].contains(currentScreen) && issue.detailedDescription.contains("WebAccessibilityObjectWrapper")
        }
        // The rendered recipe note (web view) can report one "Element has no description" without an element (no label, no identifier,
        // frame 0×0) in the combined run (see `audit`: the elements of findings can no longer be resolved after the Dynamic Type
        // check). Alone, the same screen passes (also on the lock branch, which showed this finding once in CI). The finding has no element
        // and no frame, so nothing on the screen can be fixed or matched; only the screen of the recipe note accepts it.
        if issue.auditType == .sufficientElementDescription {
            return ["Rezept-Notiz", "AX5/dark Rezept-Notiz"].contains(currentScreen)
        }
        // The parts of the project page below the weekly chart ("Projektseite Zeit", and later "Projektseite Änderungen") can report one
        // "Dynamic Type font sizes are unsupported" without an element (no label, no identifier, frame 0×0) in the full run: collect run
        // of 2026-11-26 (full local run, both default-size and part "Projektseite Zeit"); the single run of the audit class reported the
        // legend entries of the time chart with their elements, and the entries for them (see the Dynamic Type entry of the project
        // page) match there. The finding has no element and no frame, so only these screens accept it, for this audit type only.
        // The page of a person and the start sheet with the suggestion of the friends report the same finding without an element: 4 of 4
        // repetitions on "Person" and 1 of 4 on "Tagesstart (Freunde)" (collect run 49006208740 of 2026-12-12); a CI run of the page
        // (49040686430) failed on it once more.
        if issue.auditType == .dynamicType {
            return ["Projektseite Zeit", "Projektseite Änderungen", "Person", "Tagesstart (Freunde)"].contains(currentScreen)
        }
        // The card of "Artikel übersetzen" also reports one "nearly passed" contrast finding without an element (the grey second line or the
        // button on the material of the card; the same texts are reported with their frames and covered by the entries below).
        if issue.auditType == .contrast { return currentScreen == "Einkaufsliste › Karte „übersetzen“" }
        guard issue.auditType == .textClipped else { return false }
        // The card of "Artikel übersetzen" reports two clipped texts without an element (frame 0×0) in the default size; its texts are
        // reported with their own frames and covered by the entries below (the card is a plain stack of texts and buttons, nothing is cut).
        // "Planen (Tag)" and "Planen (Tag, Erinnerung)" (the same grid with the bell on one appointment) at the default size: once the screen has settled, the hour grid has scrolled to "now" (realign on "Heute") and the
        // suggestion card above it ("Derselbe Termin?") lies partly behind the bar. The audit reports the cut card text as "may be clipped"
        // without an element (frame 0×0); the screenshot of the run shows the text only scrolled under the bar, not cut in its own frame.
        // "Einstellungen › KI › Sprache" in the largest text size: the one clipped text of this page is the toggle label "Mikrofon in Gesprächen"
        // (entry above: the label wraps completely, the audit counts the height of the row as clipped). When the page is opened directly
        // with `-TagwerkUITestScreen` the audit reports it without its element; reached through the settings list it came with the element
        // (frame 36, 276, 236 × 187 in both cases, the same single finding on the page).
        // "Projektseite Änderungen" (the status history of the project page): one "may be clipped" without an element (no label, no
        // identifier, frame 0×0), seen in a local run of the audit class on 2026-11-27 and as "unconfirmed" in a CI run (reported by one
        // of the two passes that a finding needs); the section is a plain list of rows that grows with the text size and the AX5 run
        // checks the clipping of the page. Stays on the device test list (large text).
        // "Projektseite Zeit": the same finding in the collect runs of 2026-12-03: once in each of two runs with the row "Board" (#355) at the
        // head of the page, and 7 times in a run in which the row was switched off, so the row does not cause it; the page is the same plain
        // list and the AX5 run checks its clipping.
        return currentScreen == "Projektseite Änderungen" || currentScreen == "Projektseite Zeit" || currentScreen == "Notizenliste" || currentScreen == "Einkaufsliste › Karte „übersetzen“" || currentScreen == "Planen (Tag)" || currentScreen == "Planen (Tag, Erinnerung)"
            || currentScreen == "AX5/dark Einstellungen › KI › Sprache"
            // "Freunde": one "may be clipped" without an element (no label, no identifier, frame 0×0) in 4 of 4 repetitions of the collect run
            // 48947105098 (2026-12-12), at the default size; the list is a plain list of rows that grows with the text size, and the AX5 run
            // checks its clipping. Stays on the device test list (large text).
            || currentScreen == "Freunde"
            || (currentScreen == "Rezepte" && issue.detailedDescription.contains("UISearchBarTextField"))
    }

    /// The first entry of the list that covers a finding with an element, with the pattern that matched.
    private static func matchingEntry(_ issue: XCUIAccessibilityAuditIssue, element: XCUIElement) -> (index: Int, pattern: String)? {
        func matches(_ text: String, _ pattern: String) -> Bool { text.range(of: "^(\(pattern))$", options: .regularExpression) != nil }
        // Every read of an element property is a query of its own and slow, so the properties come from one snapshot of the element
        // (one query). When the element cannot be snapshotted, the three reads run as before and fail the same way.
        let label: String, identifier: String, elementType: XCUIElement.ElementType
        if let snapshot = try? element.snapshot() {
            (label, identifier, elementType) = (snapshot.label, snapshot.identifier, snapshot.elementType)
            stats.elementQueries += 1
        } else {
            (label, identifier, elementType) = (element.label, element.identifier, element.elementType)
            stats.elementQueries += 3
        }
        let index = entries.firstIndex { entry in
            guard entry.auditType == issue.auditType, entry.screens == nil || entry.screens?.contains(currentScreen) == true,
                  entry.elementType == nil || entry.elementType == elementType else { return false }
            return entry.labels.contains { pattern in
                matches(label, pattern) || (!identifier.isEmpty && matches(identifier, pattern))
            }
        }
        guard let index else { return nil }
        noteHit(of: index)
        let pattern = entries[index].labels.first { matches(label, $0) || (!identifier.isEmpty && matches(identifier, $0)) } ?? ""
        return (index, pattern)
    }

    /// Collect mode only: lets the report of `scripts/stress-audits.sh --collect` list the entries that no finding of a full
    /// run matched (dead entries). Every entry is written once per process as ENTRY-DEFINED, every first match as ENTRY-HIT.
    private static var matchedEntries: Set<Int> = []
    private static var loggedDefinitions = false

    private static func noteHit(of index: Int) {
        guard collectsFindings, matchedEntries.insert(index).inserted else { return }
        recordLine("ENTRY-HIT \(index)\n")
    }

    /// Collect mode with `AUDIT_COLLECT_ALL=1` (`scripts/stress-audits.sh --collect-all`): every finding is written, the accepted ones with
    /// the index and the pattern of the entry that covers them ("accepted=3:Überfällig"; "accepted=rule" for the fixed rules for
    /// findings without an element), the others with "accepted=-". The patterns of all entries are written as PATTERN-DEFINED.
    private static var collectsAll: Bool { collectsFindings && ProcessInfo.processInfo.environment["AUDIT_COLLECT_ALL"] == "1" }

    private static func logDefinitionsOnce() {
        guard collectsFindings, !loggedDefinitions else { return }
        loggedDefinitions = true
        for (index, entry) in entries.enumerated() {
            let screens = entry.screens.map { "\($0.count) screen(s): \($0.prefix(2).joined(separator: ", "))" } ?? "all screens"
            recordLine("ENTRY-DEFINED \(index) | \(entry.auditType.rawValue) | \(screens) | \(entry.labels.prefix(3).joined(separator: ", "))\n")
            if collectsAll { entry.labels.forEach { recordLine("PATTERN-DEFINED \(index) | \($0)\n") } }
        }
    }

    // MARK: Collect mode

    /// With `TEST_RUNNER_AUDIT_COLLECT_FILE=<path>` the audits do not fail; every finding that is not on the allowlist is appended to the file instead
    /// (with `TEST_RUNNER_AUDIT_COLLECT_ALL=1` every finding, see `collectsAll`). Used to list the findings that are neither fixed nor on the allowlist,
    /// and to measure which entries still cover a finding.
    private static var collectFile: String? { ProcessInfo.processInfo.environment["AUDIT_COLLECT_FILE"] }
    static var collectsFindings: Bool { collectFile != nil }

    static var currentScreen = ""

    /// Cost of judging the findings of one `audit` call, written to `<collect file>.stats` in collect mode (one line per audit call):
    /// the time of `performAccessibilityAudit`, the time of matching the findings against the allowlist (`coverage(of:element:)`,
    /// which includes the queries of the element) and the number of queries of the element. Measurement only; it does not change a result.
    private struct Stats {
        var auditSeconds = 0.0
        var matchSeconds = 0.0
        var findings = 0
        var elementQueries = 0
    }
    private static var stats = Stats()

    private static func recordStats(screen: String) {
        defer { stats = Stats() }
        guard let path = collectFile else { return }
        let line = String(format: "%@ | findings=%d auditSeconds=%.2f matchSeconds=%.2f elementQueries=%d\n", screen, stats.findings,
                          stats.auditSeconds, stats.matchSeconds, stats.elementQueries)
        let statsPath = path + ".stats"
        if let handle = FileHandle(forWritingAtPath: statsPath) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? line.write(toFile: statsPath, atomically: true, encoding: .utf8)
        }
    }

    private static func record(_ issue: XCUIAccessibilityAuditIssue, element: XCUIElement?, coverage: Coverage) {
        var accepted = ""
        if collectsAll {
            switch coverage {
            case .entry(let index, let pattern): accepted = " accepted=\(index):\(pattern)"
            case .elementlessRule: accepted = " accepted=rule"
            case .underSystemBar(let bar): accepted = " accepted=\(bar)"
            case .none: accepted = " accepted=-"
            }
        }
        recordLine("\(currentScreen) | \(issue.auditType.rawValue) | \(issue.compactDescription) | label=\(element?.label.replacingOccurrences(of: "\n", with: "⏎") ?? "-") "
            + "frame=\(element?.frame ?? .zero) id=\(element?.identifier ?? "-") type=\(element?.elementType.rawValue ?? 0)\(accepted)\n")
    }

    private static func recordLine(_ line: String) {
        guard let path = collectFile else { return }
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? line.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }
}
