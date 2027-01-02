import AppIntents

/// One filter for both notification deferral and a temporary focus profile.
/// iOS runs it with the chosen value when a Focus starts and with the default value when it ends, in the app's process
/// like the other App Intents. The filter needs no entitlement; it is a plain App Intent.
struct QuietFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Fokusprofil und Mitteilungen"
    static let description: IntentDescription? = IntentDescription(
        "Wähle für diesen Fokus ein Timer-Profil oder halte Mitteilungen bis zum Ende des Fokus zurück. Beides ist optional.")

    @Parameter(title: "Fokusprofil")
    var profile: FocusProfileEntity?

    @Parameter(title: "Aufgaben und Deadlines zurückhalten", default: false)
    var silencesNotifications: Bool

    @Dependency private var services: IntentServices

    var displayRepresentation: DisplayRepresentation {
        if profile != nil {
            return DisplayRepresentation(title: silencesNotifications ? "Fokusprofil und Mitteilungen" : "Fokusprofil")
        }
        return DisplayRepresentation(title: silencesNotifications ? "Mitteilungen nach dem Fokus" : "Mitteilungen wie gewohnt")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await services.applyFocusFilter(silence: silencesNotifications, profileID: profile?.id)
        return .result()
    }
}
