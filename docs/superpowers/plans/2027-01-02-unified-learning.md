# Unified Learning Implementation Plan

**Goal** — One offline iPhone workspace for notes, cards, exams, calendar capacity, file migration and optional reviewed drafts.

**Architecture** — SwiftData stores the shared note tree and the only card history. TagwerkCore derives schedules and capacity from validated values. Existing record types keep their keys so sync and encrypted restore can validate the same graph.

**Tech Stack** — Swift 6, SwiftUI, iOS 27.0, SwiftData, CloudKit, PDFKit, Swift Testing, XCTest.

**Spec** — Review workspace `review-unified-learning-d5c2a8147b1e1483/review/unified-learning/{spec.md,mockups.html,png/,Tagwerk-Lernbereich-Mockups.pdf}` and `review-design-audit-plu-d9ebc59a6ae335ff/Designaudit-B24/Audit.md` items 04, 09, 10, 18 and 20. January 2 approval supersedes the proposed depth limit, fuzzy matching and M2/M3.

## Global Constraints

- Use isolated worktrees for independent tasks. Integrate small commits on feature/unified-learning-remnote-jan02 in dependency order. No PR, merge, release, production iCloud, telemetry, account or real document tests.
- iPhone only. M1 includes Files, AirDrop, Share and keyboard shortcuts. No background folder sync.
- No new rights from a module toggle. Recheck lock, deletion, module and private ancestry before display, count, proposal, transfer, calendar and widget access. Never copy a protected source into a public field.
- DE/EN string catalog, system colors, 44 pt controls, Dynamic Type through AX5, VoiceOver labels and order. Render math locally. Synthetic fixtures only.
- Paths below use Core = app/Packages/TagwerkCore/Sources/TagwerkCore, Tests = app/Packages/TagwerkCore/Tests/TagwerkCoreTests, App = app/Tagwerk, Unit = app/TagwerkTests and UI = app/TagwerkUITests.
- Write tests first. Inspect the old behavior against each assertion. Push the integrated checkpoint before invoking scripts/ci-remote-test.py with the specified selection. Bundle identical fast checks per revision. No independent local build or simulator, no full suite. Require exit 0 before accepting a gate.

## Integration checkpoints

A checked implementation item identifies code on the feature branch. Each verification item stays open until the corresponding Apple-platform run passes. The branches of the note tree, cards and media must survive restore together.

| Gate | Implementation | Remaining evidence |
| --- | --- | --- |
| Notes and cards | Shared outline, regular Notes edits, explicit remapping, direct folder and document practice, live links and backlinks, daily activity | Reopen edited notes, verify access after relocking, run the dashboard in German and English at AX5 |
| Scheduling and continuity | Per-card algorithm, replay, exam projection, calendar capacity, focus queue, v7 manifest, independent review union and source-deletion choice | Run the two-store sync and encrypted disk recovery tests, including malformed metadata and failed publication |
| Transfer and media | File preview, per-item diagnostics, commit and undo, portable archives, local masks, PDF sources, reviewed suggestions | Run import and rollback tests on Apple platforms, inspect file-provider handoff, check raster rendering and alternative labels |

Focused checks on synthetic data exercised 112 core cases, 22 planning cases, 27 import cases and four deletion combinations in the Swift interpreter. The import checks used SQLite, zlib and Zstandard. Platform-specific storage, digest and image APIs had substitutes. The file-selection check covered 180 levels and rejected a symlink. An early targeted iPhone run passed at `6b72fd13`. That run predates the combined UI.

The portable JSON, Markdown and CSV formats preserve the same validated archive. External book files, task stores and calendar access remain separate. Only supported local image files and unambiguous mask geometry are eligible. Unknown RemNote mask metadata, missing media, unlinked history and unsupported Anki templates must appear in diagnostics. Import and reversal require a verified encrypted safety copy. A changed destination or later review blocks destructive reversal of the affected records.

## Review Focus

1. A disconnected cycle containing a private ancestor must never expose descendants (1).
2. A pasted duplicate, moved gap or removed separator must never inherit someone else's review (2, 6).
3. An old offline writer returning after the last deletion must fail before upload (4).
4. Adjacent exams across daylight saving must consume the shared first review once (8).
5. A changed import target or media path collision between preview and commit must leave the store intact (10, 12).

## Migration and rollback gates

Keep v1 UUIDs, review order, manual unit answers and day arithmetic. Missing scheduler means classic. Keep the existing nonoptional deck foreign key and use a generated note deck. Keep block IDs and binding metadata with their owning data. New optional values default to nil. Validate IDs, references, kinds and versions before replacing any row. Reject unsupported versions explicitly. No inferred history on ambiguous imports.

Builds 24/25 must reject snapshot v7 before merge, including combinations with v6 counters and v4 profiles. Keep a sticky learning marker after deletion. Use one change tag for atomic publication. Separate large immutable payloads by digest with the manifest committed last. Never publish an unvalidated merge. Encrypted backup schema 3 must still open 1/2. Test in-memory and on disposable disk stores before enabling writers. Roll back by stopping sync, retaining the current data and restoring a verified encrypted pre-change copy into an isolated compatible store. Never rewrite a v7 snapshot as v6, destructively downgrade a database or automatically discard later reviews.

## Stage 1 — shared notes and cards

### Task 1: Shared folder tree

- [ ] In Tests/NoteFolderRulesTests.swift and Unit/NoteStoreTests.swift assert creation and movement beyond depth 10, a deep chain, deterministic sibling order, cycle rejection, orphan recovery, private cycle closure and unchanged system restrictions.
- [x] Replace the recursive scans in Core/NoteFolderRules.swift with indexed iterative traversal. Preserve tree(_:) -> [NoteFolderNode], subtreeIDs(of:in:), noteCounts and privateFolderIDs. Remove maximumDepth and tooDeep including UI catches in App/Notes/{NoteFolderPickerSheet,NotesFoldersView}.swift. Inspect dependent search, sections, selection and nested UI for recursion and quadratic paths.
- [ ] Verify NotesUITests --fast yes. Commit shared folder traversal and regression tests.

### Task 2: Outline identity and parser

- [ ] Add Tests/LearningOutlineTests.swift for escaped delimiters, fenced/inline code, math, nested bullets, multiple gaps, repeated text, reordered gaps, line removal and external replacement. Assert unchanged IDs on identified edits and zero automatic history transfer for ambiguity.
- [x] Add Core/LearningOutline.swift. Expose LearningBlock(id: UUID, depth: Int, text: String), LearningOutline.parse(_ blocks: [LearningBlock]) -> [LearningPrompt] with blockID, direction, front, back, breadcrumb and kind. Support ==, >>, <<, <>, ::, ;;, >>> descendants and {{answer|hint}}. Provide lossless Markdown conversion and stable binding reconciliation with explicit unresolved/suspended outcomes. Only stable identity or unambiguous exact matches. No SwiftData or RecallLibrary edits.
- [ ] Verify RecallUITests --fast yes. Commit parser and identity tests.

### Task 3: Deterministic FSRS-6 core

- [ ] Add Tests/FSRS6Tests.swift. Check all four grades, fixed reference sequence, same-day relearning, delayed lapse, 90/95 percent retention and invalid numeric inputs.
- [x] Implement Core/FSRS6.swift with public FSRS6.Grade (again, hard, good, easy), FSRS6.State, FSRS6.review(_ grade: Grade, elapsedDays: Int, previous: State?, retention: Double = 0.9) throws -> State. State exposes stability, difficulty, intervalDays. Pin the 21 weights, deterministic rounding and retention policy. Record source/version and required license. Do not edit RecallRating or other existing types.
- [ ] Verify RecallUITests --fast yes. Commit scheduler and vectors.

### Task 4: Version fence and backup gate

- [ ] Add Unit/LearningVersionTests.swift for v1–6 compatibility, v7 with counters and profiles, unknown versions, stripped marker, empty catalog and old reader. Exercise two CloudSync stores, offline changes, stale upload and future backup rejection.
- [x] Change App/Cloud/{CloudSnapshot,CloudSync,FocusProfileCloud}.swift and Core/BackupRules.swift. Extend CloudSnapshot.forSync with tracksLearning: Bool and validate before merge. Reuse change-tag checks. Add v7 only on learning adoption and preserve it on later writes. Check backup header before restore.
- [ ] Verify RecallUITests --fast yes. Commit fence before enabling any new persistent field.

### Task 5: Canonical archive

- [ ] Extend Unit/Recall{Store,Cloud,Backup}Tests.swift for v1 roundtrip, suspended siblings, malformed references, concurrent review union, delete versus edit, encryption and restore failure.
- [x] Extend Core/RecallLibrary.swift and App/Recall/{RecallRecords,RecallStore,RecallCloud}.swift. Add v2 optional deck folder and batch IDs, typed prompt identity, media, provenance, scheduler and suspension. Keep reviews append-only. Preserve metadata through edits. Register note metadata in App/Notes/{NoteRecord,NoteFolderRecord}.swift and App/Backup/BackupEntities.swift. Validate merged sources and attachment ownership. Never use a losing conflict choice to drop distinct reviews silently.
- [ ] Verify RecallUITests --fast yes and BackupCoverage. Commit archive and merge logic separately.

### Task 6: Single entry and authoring

- [ ] Add UI/LearningUITests.swift for all four old switch pairs, widget opt-in, empty library/deck, due and finished states, marked folders, edit/reopen/reattach and denied access.
- [x] Unify App/Settings/AppModule.swift and plugin routing, preserve both deep links. Compose App/Learning/LearningPage.swift from one queue, exam and study-folder sections. Reuse existing editors. Integrate App/Notes/NoteEditorView.swift and LearningOutlineEditor.swift with indent, fold, shortcuts, prompt counts, unresolved binding review, manual card preview, styles and local math. Commit source and cards together. Show audit 09 and the exam example from 18 without writing sample data.
- [ ] Verify LearningUITests and RecallUITests. Commit entry, authoring and localization in testable slices.

## Stage 2 — practice, planning and sync

### Task 7: Practice

- [ ] Test Unit/RecallSessionTests.swift for a lone failed card, spaced siblings, cancellation, variable duration, duplicate retries and v1 exact replay.
- [x] Wire FSRS6 into Core/RecallLibrary.swift and App/Recall/{RecallSession,RecallStudyView}.swift. Keep legacy SM-2 behavior. Record grade, optional time and duration. Offer scheduler and retention selection, scope and duration filters. Retry after three intervening cards or at end without a second day count.
- [ ] Verify RecallUITests --fast yes. Commit queue and practice UI.

### Task 8: Exam projection and focus

- [ ] In Tests/StudyPlanTests.swift test the same card via note, deck and two folders across two deadlines, DST, buffer, blocked calendar and manual answers. Assert one 45 s first exposure and 20 s per projected recurrence by default.
- [x] Extend Core/{StudyGoal,StudyGoalArchive,StudyPlan}.swift with optional scopes and pace. Resolve visible unique IDs in App/Study/StudySchedule.swift. Carry projected states across sorted deadlines, aggregate seconds before rounding and subtract existing task budgets. Route StudyBlockFocus to the canonical queue. Preserve neutral calendar titles and manual units.
- [ ] Integrate audit 04/10/18/20 in StudyEditor, StudyGoalsPage and StudyScheduleSection within Learning. Show permission gaps first, selection distinct from booking, daily load before zero shortfall, week headers before dated rows. Verify StudyScheduleUITests and StudyFocusUITests --fast yes. Commit projection then UI.

### Task 9: Large offline libraries

- [ ] Test Unit/CloudSyncTests.swift with 5,000 synthetic cards, concurrent same-card answers, attachment corruption, offline retry and failed publication.
- [x] Implement App/Cloud/LearningCloud.swift as versioned immutable learning assets under the existing atomic manifest. Extend CloudDatabase and CloudLocalStore validation, staging and recovery. Confirm backup roundtrip independent of network.
- [ ] Verify LearningUITests --fast yes. Commit asset support only after two-store convergence.

## Stage 3 — portable content

### Task 10: Safe archive input

- [ ] Test Tests/LearningArchiveTests.swift with synthetic ZIP, TAR, gzip, traversal, links, duplicate normalized names, checksum failure, truncation and expansion past a configured resource budget.
- [x] Implement Core/LearningArchive.swift with LearningArchive.read(_ data: Data) throws -> [String: Data]. Use validated relative paths, bounded decompression and integrity verification. No writes or network.
- [ ] Verify RecallUITests --fast yes. Commit archive reader.

### Task 11: Format adapters

- [ ] Add synthetic Unit/LearningImportTests.swift fixtures for RemNote JSON, Markdown trees, Anki SQLite packages with and without scheduling, unsupported templates, masks, absent media and duplicate identities.
- [x] Implement App/Learning/{RemNoteReader,AnkiReader,LearningImport}.swift. Convert validated entries to LearningImportPreview with provenance, counts, hierarchy, conflicts and exportable diagnostics. Accept only evidenced mappings. Never execute templates, fetch media or invent reviews.
- [ ] Verify LearningUITests --fast yes. Commit readers separately.

### Task 12: Preview, export and undo

- [ ] Test Unit/LearningTransferTests.swift for idempotent reimport, stale preview, failed safety copy, atomic rollback, changed reviews after import, protected sources and v2 roundtrips.
- [x] Add App/Learning/{LearningTransfer,LearningTransferView}.swift, extend RecallExchange and TagwerkShare. Preview before mutation. Recheck identities and permissions, skip/add/update while retaining history. Stage files and encrypted safety copy before save. Store batch provenance and prior values. Undo only verified changes, disclose conflicts and preserve subsequent work. Offer complete JSON, Markdown and CSV with media and explicit plaintext warning.
- [ ] Verify LearningUITests through Files/share and cancellation. Commit transaction then UI.

### Task 13: Media and drafts

- [ ] Test Unit/LearningMediaTests.swift for normalized rectangles, changed image, PDF page anchors, source relock and invalid proposals. Exercise unavailable local model, revoked consent and edit/reject/accept without network.
- [x] Implement App/Learning/{LearningMediaEditor,LearningDrafts}.swift and wire book selection and outline toolbar. Use attachment storage, one sibling per mask, PDF cropping and accessible controls. Only explicitly selected content, local first, existing voluntary cloud choice plus consent, credential and privacy checks. No fallback or automatic insertion.
- [ ] Verify LearningUITests --fast yes in DE/EN, dark and AX5. Commit media and draft flows separately. Report verified SHAs and gaps before integration review.

## Format references

- [FSRS algorithm, version 6 section](https://github.com/open-spaced-repetition/awesome-fsrs/wiki/The-Algorithm) and [py-fsrs v6.3.2 MIT terms](https://github.com/open-spaced-repetition/py-fsrs/blob/v6.3.2/LICENSE).
- [RemNote export documentation](https://help.remnote.com/en/articles/7898019-exporting-and-printing-notes) describes Complete without embedded images/PDFs. No stable JSON schema is assumed.
- [Anki packaged decks](https://docs.ankiweb.net/manual/exporting) allow optional history and media. Presence must be checked independently.
