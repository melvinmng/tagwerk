/// Accessibility identifiers the UI tests use to find elements. They are not texts and not localized.
/// Naming scheme: `area.element`, English. This file is also compiled into the UI test target (UI tests
/// cannot import the app module), so it must not import anything from the app.
enum AccessibilityID {
    enum App {
        /// Invisible marker that appears once the demo data of the UI test mode exists.
        static let demoReady = "app.demoReady"
    }

    enum Forecast {
        static let setting = "forecast.setting"
        static let entry = "forecast.entry"
        static let summary = "forecast.summary"
        static let simulation = "forecast.simulation"
        static let history = "forecast.history"
        static let days = "forecast.days"
        static let advance = "forecast.advance"
        static let probe = "forecast.probe"
        static let hours = "forecast.hours"
        static let task = "forecast.task"
        static let limit = "forecast.limit"
        static let earlierDay = "forecast.earlierDay"
    }

    enum WeekPlanning {
        static let openCalendar = "weekPlanning.calendar"
        static let resume = "weekPlanning.resume"
        static let assign = "weekPlanning.assign"
        static let task = "weekPlanning.task"
        static func day(_ key: String) -> String { "weekPlanning.day.\(key)" }
        static func choice(_ key: String) -> String { "weekPlanning.choice.\(key)" }
    }

    enum Wake {
        static let cancelFollowUp = "wake.cancelFollowUp"
    }

    enum Focus {
        /// The bar above the tab bar while a focus session runs.
        static let bar = "focus.bar"
        /// The round buttons of the focus sheet.
        static let stop = "focus.stop"
        static let pause = "focus.pause"
        static let done = "focus.done"
        /// "▶ Fokus" on a time block in the plan.
        static let planButton = "focus.planButton"
        /// "Starten" of the start sheet. The day start card of "Planen" has a button "Starten" too (shown in the morning), so tests
        /// find the sheet's button by identifier.
        static let startSheetStart = "focus.startSheet.start"
        static let pomodoro = "focus.startSheet.pomodoro"
        static let customDuration = "focus.startSheet.customDuration"
        static func presetDuration(_ minutes: Int) -> String { "focus.startSheet.preset.\(minutes)" }
    }

    enum Advice {
        /// The row "Rat des Tages" in "Planen" and its "×".
        static let row = "advice.row"
        static let rowDismiss = "advice.row.dismiss"
        /// The two buttons of the card, the motto and the headings of the back.
        static let showAnswer = "advice.showAnswer"
        static let hideAnswer = "advice.hideAnswer"
        static let motto = "advice.motto"
        static let sectionIdea = "advice.section.idea"
        static let sectionReason = "advice.section.reason"
        static let sectionPractice = "advice.section.practice"
        /// "Alle 30 Karten": the link in the sheet and the row in the settings.
        static let allCards = "advice.allCards"
        /// The row of today's card in the list (it carries the mark "Heute" in its label), another row of the list and the heading of
        /// a part.
        static let todayRow = "advice.todayRow"
        static func listRow(_ number: Int) -> String { "advice.listRow.\(number)" }
        static func part(_ number: Int) -> String { "advice.part.\(number)" }
        /// The three switches in "Einstellungen › Routinen".
        static let enabled = "advice.enabled"
        static let showsInMorning = "advice.showsInMorning"
        static let showsInPlan = "advice.showsInPlan"
    }

    enum Friends {
        static let circleFilter = "friends.circleFilter"
        static let resetFilters = "friends.resetFilters"
        static let calendarQuestion = "friends.calendar.question"
        static let calendarAccept = "friends.calendar.accept"
        static let calendarDecline = "friends.calendar.decline"
        static let calendarExplanation = "friends.calendar.explanation"
        /// The row "Freunde" at the head of "Aufgaben".
        static let entryRow = "tasks.friends"
        /// "n weitere zeigen" under "Jetzt melden".
        static let showMore = "friends.showMore"
        /// The row of a person on the page "Freunde", named by the first name.
        static func row(_ name: String) -> String { "friends.row.\(name)" }
        /// The "+" menu of the page and its two entries.
        static let addMenu = "friends.add"
        static let addFromContacts = "friends.addFromContacts"
        static let emptyAddFromContacts = "friends.empty.addFromContacts"
        /// The button "Heute gesehen" of a row that has no date yet, named by the first name.
        static func seenToday(_ name: String) -> String { "friends.seenToday.\(name)" }
        static let addWithoutContact = "friends.addWithoutContact"
        /// The sheet that takes people over from the contact picker.
        static let importCircle = "friendImport.circle"
        static let importConfirm = "friendImport.confirm"
        static let importCancel = "friendImport.cancel"
        /// The sheet "Kontakt festhalten".
        static let contactForm = "friendContact.form"
        static let contactKind = "friendContact.kind"
        static let contactWhen = "friendContact.when"
        static let contactDate = "friendContact.date"
        static let contactNote = "friendContact.note"
        static let contactCancel = "friendContact.cancel"
        static let contactSave = "friendContact.save"
        /// The buttons of the page of a person.
        static let detailSeenToday = "friendDetail.seenToday"
        static let detailLogContact = "friendDetail.logContact"
        static let detailStatus = "friendDetail.status"
        static let historyRow = "friendDetail.historyRow"
        static let historySearch = "friendDetail.historySearch"
        static let historyClearSearch = "friendDetail.historyClearSearch"
        static let detailShowAll = "friendDetail.showAll"
        static let detailNote = "friendDetail.note"
        static let detailCircle = "friendDetail.circle"
        static let detailCustomToggle = "friendDetail.customToggle"
        static let detailCustomStepper = "friendDetail.customStepper"
        static let detailRename = "friendDetail.rename"
        static let detailRefresh = "friendDetail.refresh"
        static let detailDelete = "friendDetail.delete"
        static let detailDeleteConfirm = "friendDetail.deleteConfirm"
        /// Task, later, pause and the birthday by hand on the page of a person.
        static let detailAdopt = "friendDetail.adopt"
        static let detailTaskOpen = "friendDetail.taskOpen"
        static let detailLater = "friendDetail.later"
        static let detailCancelPostponement = "friendDetail.cancelPostponement"
        static let detailPause = "friendDetail.pause"
        static let detailBirthdayToggle = "friendDetail.birthdayToggle"
        static let detailBirthdayMonth = "friendDetail.birthdayMonth"
        static let detailBirthdayDay = "friendDetail.birthdayDay"
        /// The section "Heute melden bei" of the morning start.
        static let morningRow = "friendMorning.row"
        static let morningAdopt = "friendMorning.adopt"
        static let morningLater = "friendMorning.later"
        static let morningAdopted = "friendMorning.adopted"
        /// The question above the sheet that follows the ticking off of the task of a friend.
        static let contactPromptTitle = "friendContact.promptTitle"
        /// The sheet "Person ohne Kontakt anlegen".
        static let addGivenName = "friendAdd.givenName"
        static let addNameWarning = "friendAdd.nameWarning"
        static let addFamilyName = "friendAdd.familyName"
        static let addCircle = "friendAdd.circle"
        static let addSave = "friendAdd.save"
        static let addCancel = "friendAdd.cancel"
        /// The name editor for a person without a linked contact.
        static let renameGivenName = "friendRename.givenName"
        static let renameFamilyName = "friendRename.familyName"
        static let renameSave = "friendRename.save"
        static let renameCancel = "friendRename.cancel"
        /// The page Einstellungen › Freunde.
        /// `circle` is the raw value of the circle: close, friends or acquaintances.
        static func settingsCircle(_ circle: String) -> String { "friendsSettings.circle.\(circle)" }
        static let settingsMorning = "friendsSettings.morning"
        static let settingsEvening = "friendsSettings.evening"
        static let settingsCalendar = "friendsSettings.calendar"
        static let settingsDeleteAll = "friendsSettings.deleteAll"
        static let settingsDeleteAllConfirm = "friendsSettings.deleteAllConfirm"
    }

    enum EventReminders {
        /// The row "Erinnerungen" in the detail sheet of an event or time block; its value is the short form of the alarms.
        static let row = "eventReminders.row"
        static let fireDatePreview = "eventReminders.fireDatePreview"
    }

    enum Meeting {
        static let prepare = "meeting.prepare"
        static let note = "meeting.note"
        static let upcoming = "meeting.upcoming"
        static let followUp = "meeting.followUp"
        static let decisions = "meeting.decisions"
        static let contact = "meeting.contact"
        static let addAction = "meeting.addAction"
        static let actionTitle = "meeting.actionTitle"
        static let waiting = "meeting.waiting"
        static let followUpDate = "meeting.followUpDate"
        static let addDraft = "meeting.addDraft"
        static let confirm = "meeting.confirm"
        static let completed = "meeting.completed"
    }

    enum EventLink {
        static let open = "entry.link.open"
        static let copy = "entry.link.copy"
    }

    enum EventEdit {
        static let title = "eventEdit.title"
        /// The field "Ort" of the event form.
        static let location = "eventEdit.location"
        static let allDay = "eventEdit.allDay"
        static let startDate = "eventEdit.startDate"
        static let startTime = "eventEdit.startTime"
        static let endDate = "eventEdit.endDate"
        static let endTime = "eventEdit.endTime"
        static func duration(_ minutes: Int) -> String { "eventEdit.duration.\(minutes)" }
        static let overlap = "eventEdit.overlap"
        /// The button "Folgen prüfen" of the form "Neuer Termin" (opens the event probe).
        static let checkConsequences = "eventEdit.checkConsequences"
    }

    enum EventProbe {
        /// The "＋" menu of "Planen" and its two entries.
        static let plusMenu = "plan.addMenu"
        static let menuNewEvent = "plan.addMenu.newEvent"
        static let menuProbe = "plan.addMenu.probe"
        /// The sheet "Terminprobe": the button in the navigation bar that leaves it ("Verwerfen", "Schließen" without calendar access).
        static let discard = "eventProbe.discard"
        /// The input.
        static let title = "eventProbe.title"
        static let location = "eventProbe.location"
        static let allDay = "eventProbe.allDay"
        static let duration = "eventProbe.duration"
        static let travelMinutes = "eventProbe.travelMinutes"
        static let noTravel = "eventProbe.noTravel"
        /// The sentence that names the result, the sections and the entries.
        static let summary = "eventProbe.summary"
        static let timeline = "eventProbe.timeline"
        static let timelineEntry = "eventProbe.timelineEntry"
        static let draftBlock = "eventProbe.draftBlock"
        static let freeTime = "eventProbe.freeTime"
        static let deadlines = "eventProbe.deadlines"
        static let displaced = "eventProbe.displaced"
        static let displacedBlock = "eventProbe.displacedBlock"
        static let coverageNote = "eventProbe.coverageNote"
        static let note = "eventProbe.note"
        /// "Übernehmen …" in the bar at the bottom.
        static let accept = "eventProbe.accept"
        static let acceptNote = "eventProbe.acceptNote"
        /// The confirmation sheet: "Termin eintragen" or "Trotzdem eintragen", and "Zurück zur Probe".
        static let confirmWrite = "eventProbe.confirm.write"
        static let confirmBack = "eventProbe.confirm.back"
        static let confirmCalendar = "eventProbe.confirm.calendar"
        static let noWritableCalendar = "eventProbe.confirm.noCalendar"
        /// "Einstellungen öffnen" of the state without calendar access.
        static let openSettings = "eventProbe.openSettings"

        enum Alternatives {
            static let searching = "probe.alternatives.searching"
            static let row = "probe.alternatives.row"
            static let choose = "probe.alternatives.choose"
            static let compare = "probe.alternatives.compare"
            static let comparisonChoice = "probe.alternatives.comparisonChoice"
            static let none = "probe.alternatives.none"
            static let extend = "probe.alternatives.extend"
            static let changeInput = "probe.alternatives.changeInput"
            static let rejected = "probe.alternatives.rejected"
        }
    }

    enum Shopping {
        /// The entries "Erledigte entfernen (N)" and "Liste leeren (N) …" of the menu; the number in the title changes.
        static let removeCompleted = "shopping.removeCompleted"
        static let clearList = "shopping.clearList"
        /// The two buttons that end the recipe input: "Zutaten auf die Einkaufsliste" and "Nur als Rezept speichern".
        static let recipeToList = "shopping.recipeToList"
        static let recipeSaveOnly = "shopping.recipeSaveOnly"
        static let recipeExcerpt = "shopping.recipeExcerpt"
        static let recipeFolderSearch = "shopping.recipeFolder.search"
        static let recipeOtherNotesSearch = "shopping.recipeOtherNotes.search"
    }

    enum TaskLoad {
        static func estimate(_ minutes: Int?) -> String { "task.estimate.\(minutes ?? 0)" }
        /// The row "Anspruch" of the task editor and the text next to its title that says where the value comes from.
        static let row = "taskLoad.row"
        static let caption = "taskLoad.caption"
        /// A choice of the row or of the menu that replaces it with large text: `none`, `low`, `medium` or `high`.
        static func option(_ name: String) -> String { "taskLoad.option.\(name)" }
        static let menu = "taskLoad.menu"
        /// The submenu "Anspruch" in the context menu of a task.
        static let contextMenu = "taskLoad.contextMenu"
        /// The page Einstellungen › Tagesplaner.
        static let settingsRow = "dayPlannerSettings.row"
        static let settingsVariety = "dayPlannerSettings.variety"
        static let settingsFocus = "dayPlannerSettings.focus"
        static let settingsRecovery = "dayPlannerSettings.recovery"
        /// The default rating of a list, named by the list identifier.
        static func settingsListDefault(_ containerID: String) -> String { "dayPlannerSettings.listDefault.\(containerID)" }
    }

    enum Tasks {
        static let sourceFilter = "tasks.sourceFilter"
        static let selectionSummary = "tasks.selectionSummary"
        /// A task row (task list, search results); the title makes it unique.
        static func row(_ title: String) -> String { "tasks.row.\(title)" }
        static func completion(_ title: String) -> String { "tasks.complete.\(title)" }
        /// The title field of the task editor (a filled field has no placeholder to find it by).
        static let editorTitle = "tasks.editorTitle"
        static let editorComment = "tasks.editorComment"
        static let sharedTitle = "tasks.sharedTitle"
        static let dueToday = "tasks.new.dueToday"
        static let dueTomorrow = "tasks.new.dueTomorrow"
        static let dueNextMonday = "tasks.new.dueNextMonday"
        static let newReminders = "tasks.new.reminders"
    }

    enum SettingsAccess {
        static let calendars = "settings.access.calendars"
        static let reminders = "settings.access.reminders"
        static let health = "settings.access.health"
    }

    enum SettingsSources {
        static let activateVisible = "settings.sources.activateVisible"
        static let deactivateVisible = "settings.sources.deactivateVisible"
    }

    enum SettingsWaiting {
        static let followUpSwitch = "settings.waitingFollowUps"
        static let defaultFollowUp = "settings.waitingDefaultFollowUp"
    }

    enum PlanWaiting {
        /// The header of the section "Nachfassen" on today's page.
        static let followUp = "plan.followUp"
        static func actions(_ title: String) -> String { "plan.followUp.actions.\(title)" }
        /// The first line of the row "n wartende Aufgaben ruhen"; the button beside it has `hintShow`.
        static let waitingHint = "plan.waitingHint"
        static let hintShow = "plan.waitingHint.show"
    }

    enum Waiting {
        /// The head of the section "Warte auf" at the end of the task list: a button whose value is "eingeklappt" or "aufgeklappt".
        static let header = "tasks.waiting.header"
        /// The head of the section "Nachfassen" at the top of the task list.
        static let followUpHeader = "tasks.followUp.header"
        /// The hint row of a mark whose task is gone; the stored title makes it unique.
        static func detached(_ title: String) -> String { "waiting.detached.\(title)" }
        /// The button "Vermerk entfernen" of a hint row.
        static func removeDetached(_ title: String) -> String { "waiting.detached.remove.\(title)" }
        /// The person field, the save button and the planning switch of the sheet "Warte auf …".
        static let editorToggle = "waiting.editor.toggle"
        static let sheetPerson = "waiting.sheet.person"
        static let sheetSave = "waiting.sheet.save"
        static let sheetFutureBlocks = "waiting.sheet.futureBlocks"
        static let sheetPlanning = "waiting.sheet.planning"
        /// A suggestion chip of the person field and a choice of the follow-up day, named by their text.
        static func suggestion(_ name: String) -> String { "waiting.sheet.suggestion.\(name)" }
        static func followUpChoice(_ key: String) -> String { "waiting.sheet.followUp.\(key)" }
    }

    enum Search {
        static func shoppingHit(_ name: String) -> String { "search.shopping.\(name)" }
        static func shoppingCheck(_ name: String) -> String { "search.shopping.check.\(name)" }

        /// A hit among the repositories of the GitHub account in the search; the full name "owner/name" makes it unique.
        static func repositoryHit(_ fullName: String) -> String { "search.repository.\(fullName)" }
        /// A hit among the GitHub projects in the search; the title makes it unique.
        static func projectHit(_ title: String) -> String { "search.project.\(title)" }
    }

    enum FriendsSearch {
        /// A hit among the friends in the search; the whole name makes it unique.
        static func hit(_ name: String) -> String { "search.friend.\(name)" }
    }

    /// The question "Wen hast du heute gesehen?" in the evening wrap-up.
    enum FriendsEvening {
        /// A chip, named by the given name (the whole name while two people share the given name).
        static func chip(_ name: String) -> String { "friendsEvening.chip.\(name)" }
        static let chipPrefix = "friendsEvening.chip."
        /// "Andere …": the page "Freunde".
        static let other = "friendsEvening.other"
    }

    enum ProjectProgress {
        /// The row "Projektfortschritt" at the head of "Aufgaben".
        static let entryRow = "projectProgress.entryRow"
        /// The picker of the source filter and of the period.
        static let sourceFilter = "projectProgress.sourceFilter"
        static let periodPicker = "projectProgress.periodPicker"
        /// A project row of the overview; the title makes it unique.
        static func row(_ title: String) -> String { "projectProgress.row.\(title)" }
        /// The weekly chart of the project page.
        static let chart = "projectProgress.chart"
        /// The sections of the project page.
        static let figures = "projectProgress.figures"
        static let openItems = "projectProgress.openItems"
        static let history = "projectProgress.history"
        /// The weekly chart of the time section of the project page.
        static let timeChart = "projectProgress.timeChart"
        /// A line of the time section: "planned", "invested" or "estimate".
        static func timeRow(_ name: String) -> String { "projectProgress.timeRow.\(name)" }
        /// The sentence that says nothing was recorded in the period.
        static let timeEmpty = "projectProgress.timeEmpty"
        /// A line of the status history ("changes", "reopened", "dueDates", "planDays", "duration.<status>", "transition.<text>").
        static func statusRow(_ name: String) -> String { "projectProgress.statusRow.\(name)" }
        /// The sentence that says nothing was logged in the period, and the note about what the log covers.
        static let statusEmpty = "projectProgress.statusEmpty"
        static let statusNote = "projectProgress.statusNote"
        /// The note "Erneut laden" after a failed load.
        static let retry = "projectProgress.retry"
        /// The "+" in the toolbar of the project page ("Issue anlegen" / "Aufgabe anlegen").
        static let newTask = "projectProgress.newTask"
    }

    enum ProjectBoard {
        /// The row "Board" on the page of a project.
        static let entryRow = "projectBoard.entryRow"
        /// The bar of the columns, one entry of it, and the picker that replaces the bar at accessibility text sizes.
        static let columnBar = "projectBoard.columnBar"
        static func column(_ id: String) -> String { "projectBoard.column.\(id)" }
        static let columnPicker = "projectBoard.columnPicker"
        /// A card and its move menu; the title makes them unique.
        static func card(_ title: String) -> String { "projectBoard.card.\(title)" }
        static func cardMenu(_ title: String) -> String { "projectBoard.cardMenu.\(title)" }
        /// The sentence of an empty column, the notes of the board and "Weitere zeigen".
        static let emptyColumn = "projectBoard.emptyColumn"
        static let note = "projectBoard.note"
        static let showMore = "projectBoard.showMore"
    }

    enum Travel {
        /// The capsule "10 min zu früh" of a trip that starts before the previous event ends.
        static let warningCapsule = "travel.warningCapsule"
        static let departurePreview = "travel.departurePreview"
    }

    enum Capture {
        static let waterMetric = "capture.waterMetric"
        static let drinkDate = "capture.drinkDate"
        static let drinkBalance = "capture.drinkBalance"
        /// The budget line of the day head ("Ziel + Aktiv − Gegessen = Noch"): one element with a spoken sentence.
        static let budgetLine = "capture.budgetLine"
        /// The "Aktiv" term of the budget line, which opens the breakdown.
        static let budgetActive = "capture.budgetActive"
        /// "Erlauben" for the active energy in the settings.
        static let allowActiveEnergy = "capture.allowActiveEnergy"
        /// The note "Aktivität nicht verbunden" under the budget line.
        static let activeEnergyNotConnected = "capture.activeEnergyNotConnected"
        /// The sheet "Aktiv heute".
        static let breakdown = "capture.breakdown"
        /// The quick button "Gewicht", the number field of the weight sheet and its "Sichern" button.
        static let quickWeight = "capture.quickWeight"
        static let weightField = "capture.weightField"
        static let weightSave = "capture.weightSave"
        static let workoutStart = "capture.workoutStart"
        static let workoutEnd = "capture.workoutEnd"
        /// The weight row of the morning start.
        static let morningWeight = "capture.morningWeight"
        static let earlierGoalPlan = "capture.earlierGoalPlan"
    }

    enum Trend {
        /// The row "Verlauf und Ziele" in the capture tab, the period picker and the weight row of the trends page.
        static let entry = "trend.entry"
        static let period = "trend.period"
        static let weightRow = "trend.weightRow"
        static let weightChart = "trend.weightChart"
        static let bodyFatChart = "trend.bodyFatChart"
    }

    enum WeekReview {
        static let steps = "weekReview.steps"
        static let calorieChart = "weekReview.calorieChart"
        static let stepChart = "weekReview.stepChart"
        static let waterChart = "weekReview.waterChart"
        /// The link from the weight section of the weekly review to "Verlauf und Ziele".
        static let trendLink = "weekReview.trendLink"
        /// The line under the weight figures when the week holds no measurement.
        static let noWeight = "weekReview.noWeight"
    }

    enum BodyProfile {
        /// The section "Körper" in Einstellungen › Erfassen.
        static let readButton = "bodyProfile.readButton"
        static let heightField = "bodyProfile.heightField"
        static let birthYearField = "bodyProfile.birthYearField"
        static let sexPicker = "bodyProfile.sexPicker"
        /// "Geburtsdatum und Geschlecht in Health ändern" (opens the Health app).
        static let openHealthButton = "bodyProfile.openHealthButton"
        /// The sentence after a reading that delivered nothing.
        static let nothingDelivered = "bodyProfile.nothingDelivered"
    }

    enum GoalPlanning {
        /// The entries "Ziele planen" and "Fortschritt besprechen", the switch of the consent, and the buttons of the two sheets.
        static let planEntry = "goalPlanning.planEntry"
        static let reviewEntry = "goalPlanning.reviewEntry"
        static let consentSwitch = "goalPlanning.consentSwitch"
        static let consentAgree = "goalPlanning.consentAgree"
        static let begin = "goalPlanning.begin"
        static let packageJSON = "goalPlanning.packageJSON"
        static let signInHint = "goalPlanning.signInHint"
        static func groupSwitch(_ group: String) -> String { "goalPlanning.group.\(group)" }
        /// The second confirmation of a goal card with a warning.
        static let confirmAnyway = "goalPlanning.confirmAnyway"
    }

    enum Food {
        /// A row of "Meine Lebensmittel" in the meal sheet.
        static let row = "food.row"
        static let newButton = "food.new"
        static let nameField = "food.name"
        static let saveButton = "food.save"
        static let amountField = "food.amount"
        static let addButton = "food.add"
        static let searchField = "food.search"
        static let labelCamera = "food.labelCamera"
    }

    enum FoodLookup {
        /// The contact address field of the consent sheet and of the settings.
        static let contactField = "foodLookup.contact"
        static let agreeButton = "foodLookup.agree"
        static let toggle = "foodLookup.toggle"
        /// The row "Online suchen" below the own foods.
        static let searchRow = "foodLookup.searchRow"
        static let results = "foodLookup.results"
        static let searchButton = "foodLookup.searchButton"
        static let saveFood = "foodLookup.saveFood"
        /// The row "Strichcode scannen" in the food list, and the scan icon in the search field.
        static let scanRow = "foodLookup.scanRow"
        static let scanIcon = "foodLookup.scanIcon"
        /// The scan sheet: switch to typed digits, the field and its button, and the ways on after a result.
        static let manualEntryButton = "foodLookup.manualEntry"
        static let manualField = "foodLookup.manualField"
        static let manualSubmit = "foodLookup.manualSubmit"
        static let scanCreateFood = "foodLookup.scanCreateFood"
        static let scanAgain = "foodLookup.scanAgain"
        static let scanRetry = "foodLookup.scanRetry"
    }

    enum NoteEditor {
        /// The "+" button of the bar above the keyboard (the "Einfügen" menu).
        static let insertMenu = "noteEditor.insertMenu"
        /// "Fertig" of the full-screen drawing canvas (the note editor behind it has a "Fertig" too).
        static let drawingDone = "noteEditor.drawingDone"
        /// "Bearbeiten" of the drawing viewer.
        static let drawingEdit = "noteEditor.drawingEdit"
        /// "Fertig" of the table editor sheet.
        static let tableDone = "noteEditor.tableDone"
        static let tableNext = "noteEditor.tableNext"
        static let tableCellPrefix = "noteEditor.tableCell."
        static func tableCell(row: Int, column: Int) -> String { "\(tableCellPrefix)\(row).\(column)" }
        /// The table button of the bar above the keyboard, shown while the cursor is in a table.
        static let tableButton = "noteEditor.tableButton"
        /// "Als Aufgabe" of the bar above the keyboard in a Bible Study note.
        static let checkboxTaskButton = "noteEditor.checkboxTask"
    }

    enum DayPlanner {
        static let deadlines = "planning.day.deadlines"
        static let allDay = "planning.day.allDay"
        static let tomorrow = "planning.day.tomorrow"
        static let capacity = "dayPlanner.capacity"
        static let nextEvent = "dayPlanner.nextEvent"
        /// "Tag planen" of the capacity card: the only button that starts the rule-based planner.
        static let plan = "dayPlanner.plan"
        /// The line "Geplant wird nur, wenn du tippst …" under it.
        static let note = "dayPlanner.note"
        /// The head of the preview ("Vorschlag für heute · nach Regeln · ohne KI").
        static let preview = "dayPlanner.preview"
        /// "Anwenden (n)", "Verwerfen" and "Neu berechnen" of the preview.
        static let apply = "dayPlanner.apply"
        static let discard = "dayPlanner.discard"
        static let recompute = "dayPlanner.recompute"
        /// The hint that the data changed since the proposal.
        static let outdated = "dayPlanner.outdated"
        /// A warning line of the preview.
        static let warning = "dayPlanner.warning"
        /// The line of left-out tasks, and the sheet it opens.
        static let leftOut = "dayPlanner.leftOut"
        static let leftOutSheet = "dayPlanner.leftOutSheet"
        /// "Auf morgen legen" of a left-out task.
        static let postpone = "dayPlanner.postpone"
        /// The line of the applied plan and its "Rückgängig".
        static let applied = "dayPlanner.applied"
        static let undo = "dayPlanner.undo"
        /// The line that names blocks the person changed by hand, and the notice after "Rückgängig".
        static let changedByHand = "dayPlanner.changedByHand"
        static let undoneNotice = "dayPlanner.undoneNotice"
        /// A rule-based block in the grid and a row of the list; the suffix is the task key.
        static func block(_ taskKey: String) -> String { "dayPlanner.block.\(taskKey)" }
        /// "Ablehnen" and "Übernehmen" of the detail sheet of a placement.
        static let detailReject = "dayPlanner.detail.reject"
        static let detailAccept = "dayPlanner.detail.accept"
    }

    enum Finance {
        /// The row "Finanzen" at the head of "Aufgaben".
        static let entryRow = "tasks.finance"
        /// The switches and rows of Einstellungen › Finanzen.
        static let settingsEnabled = "finance.settings.enabled"
        static let settingsLock = "finance.settings.lock"
        static let settingsInBackup = "finance.settings.inBackup"
        static let settingsEncryption = "finance.settings.encryption"
        static let settingsVariableSpending = "finance.settings.variableSpending"
        static let settingsMargin = "finance.settings.margin"
        static let settingsBuffer = "finance.settings.buffer"
        /// The button that asks for the check before the forecast values show.
        static let settingsUnlockValues = "finance.settings.unlockValues"
        static let settingsDeleteAll = "finance.settings.deleteAll"
        static let settingsDeleteAllConfirm = "finance.settings.deleteAllConfirm"
        /// "Verstanden" of the sheet at the first switching on.
        static let introDone = "finance.intro.done"
        /// The question about the backup encryption after the sheet: its two buttons.
        static let encryptionSetUp = "finance.encryptionPrompt.setUp"
        static let encryptionNotNow = "finance.encryptionPrompt.notNow"
        /// The lock screen: "Entsperren"; the lock button in the bar of the pages.
        static let unlock = "finance.unlock"
        static let lockButton = "finance.lock"
        /// The page of the area while it is switched off (an old path in the stack).
        static let switchedOff = "finance.switchedOff"
        /// The head of the overview and its notice about old balances.
        static let netWorth = "finance.netWorth"
        static let staleHint = "finance.staleHint"
        static let staleHintButton = "finance.staleHint.button"
        /// Account actions, the empty state and the disclosure for archived accounts.
        static let balances = "finance.balances"
        static let addAccount = "finance.addAccount"
        static let emptyAddAccount = "finance.empty.addAccount"
        static let emptyState = "finance.empty"
        static let archivedSection = "finance.archivedSection"
        /// The row of an account on the overview, named by the account.
        static func accountRow(_ name: String) -> String { "finance.account.\(name)" }
        /// The sheet of an account.
        static let accountNameHint = "financeAccount.nameHint"
        static let accountName = "financeAccount.name"
        static let accountKind = "financeAccount.kind"
        static let accountLiquid = "financeAccount.liquid"
        static let accountNote = "financeAccount.note"
        static let accountFirstBalance = "financeAccount.firstBalance"
        static let accountSave = "financeAccount.save"
        static let accountCancel = "financeAccount.cancel"
        /// Balance entry sheet with the selected date, preview total and a field per account.
        static let balancesDate = "financeBalances.date"
        static let balancesTotal = "financeBalances.total"
        static func balancesField(_ name: String) -> String { "financeBalances.field.\(name)" }
        static let balancesSave = "financeBalances.save"
        static let balancesCancel = "financeBalances.cancel"
        /// Account status, actions and history rows (named by the day key).
        static let historyArchive = "financeHistory.archive"
        static let historyUnarchive = "financeHistory.unarchive"
        static let historyArchivedBadge = "financeHistory.archivedBadge"
        static let historyDelete = "financeHistory.delete"
        static let historyDeleteConfirm = "financeHistory.deleteConfirm"
        static let historyEdit = "financeHistory.edit"
        static func historyRow(_ dayKey: String) -> String { "financeHistory.row.\(dayKey)" }
        static let balanceCorrectionAmount = "financeBalanceCorrection.amount"
        static let balanceCorrectionSave = "financeBalanceCorrection.save"
        static let balanceCorrectionCancel = "financeBalanceCorrection.cancel"
        /// The "±" key above the keyboard of a money field.
        static let moneySign = "finance.money.sign"
    }

    enum Common {
        static let listSearch = "common.listSearch"
        /// The symbol button above the keyboard that closes it.
        static let hideKeyboard = "common.hideKeyboard"
    }
}
