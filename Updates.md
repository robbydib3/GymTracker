# GymTracker — Update Log

---

## 2026-05-18

### Fix: Rep and Weight Fields Auto-Reverting in Active Workout

**File changed:** `GymTracker/ActiveWorkoutView.swift`

**Problem:**
In the active workout view, the reps and weight input fields for each set were bound directly to numeric model values using SwiftUI's `TextField(value:format:)` API with a `.number` formatter. When a user tapped into a field and deleted the existing value, SwiftUI's numeric formatter would immediately snap the field back to the current bound value — making it impossible to clear the field and type a fresh number without fighting the auto-revert behavior.

**Fix:**
Replaced the numeric-bound `TextField(value:format:)` with string-based `TextField(text:)` in the `SetRow` component. Each row now holds its own local string state for the weight and reps fields. On first appearance, these strings are seeded with the template's target values so the user can see their rep/weight target as a reference. As the user types, valid numbers are parsed and synced back to the underlying model. Because the field is now string-based, clearing it leaves it blank — no snap-back occurs.

**Behavior before fix:**
- Tap into reps field (shows e.g. "10") → delete digits → field immediately reverts to "10"
- Entering a custom value required working around the auto-revert

**Behavior after fix:**
- Tap into reps or weight field → see the template target value
- Delete digits → field goes blank and stays blank
- Type any number → value saves correctly when the set is completed
- If the field is left blank when completing a set, the last valid value (the template target) is used

---

### Fix: Workout Duration Timer Pausing When App is Backgrounded

**Files changed:** `GymTracker/ActiveWorkoutState.swift`, `GymTracker/ActiveWorkoutView.swift`

**Problem:**
The total workout duration timer (shown in the active workout header) paused whenever the user switched away from the app or locked their phone. It used a `Timer` that incremented an `elapsedSeconds` counter by 1 every second. `Timer` is RunLoop-based and stops firing when the app is suspended, so the counter froze and the displayed time fell behind the real elapsed time.

**Fix:**
Changed `startElapsedTimer()` in `ActiveWorkoutState` to compute elapsed time from the absolute `startedAt` date on each tick, rather than incrementing a counter. Because elapsed time is now derived from the wall clock (`Date().timeIntervalSince(startedAt)`), it is correct regardless of how long the app was suspended. Added an `.onReceive` listener in `ActiveWorkoutView` for `UIApplication.willEnterForegroundNotification` to snap the display to the correct time the instant the user returns to the app, without waiting for the next timer tick.

**Behavior before fix:**
- User starts workout, timer reads 1:00 → backgrounds app for 2 minutes → returns to app → timer shows ~1:00 (paused while backgrounded)

**Behavior after fix:**
- User starts workout, timer reads 1:00 → backgrounds app for 2 minutes → returns to app → timer immediately shows ~3:00

---

## 2026-05-20

### Fix: Accidental Swipe-Dismiss of Template Editor Discards Unsaved Work

**File changed:** `GymTracker/TemplatesView.swift`

**Problem:**
The `TemplateEditorView` is presented as a `.sheet`, so the user could accidentally swipe it away while building a template — discarding the entered name and all added exercises with no confirmation. The Cancel toolbar button also dismissed instantly without any "are you sure?" prompt.

**Fix:**
Added a `hasUnsavedChanges` computed property to the editor that compares the current name/exercise list against the original template (or against "empty" for new templates). Attached `.interactiveDismissDisabled(hasUnsavedChanges)` to the editor's `NavigationStack` so the sheet resists swipe-down whenever there is unsaved work. The Cancel button now routes through a `.alert("Discard Changes?", …)` with "Discard" and "Keep Editing" actions when changes exist; with no input, Cancel still dismisses immediately.

**Behavior before fix:**
- Type a template name, add three exercises, accidentally swipe down → all work lost silently
- Tap Cancel after edits → instant dismissal, no warning

**Behavior after fix:**
- Swipe down with unsaved work → sheet resists, stays open
- Tap Cancel with unsaved work → "Discard Changes?" alert with Discard / Keep Editing
- Tap Cancel with no input → dismisses normally
- Editing an existing template and reverting back to the original values → Cancel dismisses without alert

---

### Fix: Rest Timer Live Activity Counts Past Zero on Lock Screen

**File changed:** `GymTrackerWidget/GymTrackerWidgetLiveActivity.swift`

**Problem:**
The Live Activity (lock screen and Dynamic Island) displayed the countdown using `Text(endDate, style: .timer)`. Once `endDate` passed, that text style continues counting upward — so on the lock screen the rest timer would tick down to 0:00 and then immediately start counting up, looking like a stopwatch instead of a finished timer.

**Fix:**
Wrapped each `Text(endDate, style: .timer)` (Dynamic Island expanded trailing, Dynamic Island compact trailing, and the lock screen ZStack center) in a `TimelineView(.explicit([.distantPast, endDate]))`. The `.distantPast` entry is the initial state so the countdown renders normally; the system schedules exactly one widget refresh at `endDate`, after which the view switches to a "Done!" label in the gym-orange color. Between the two timeline entries, `Text(endDate, style: .timer)` continues animating every second on the system clock — no extra renders needed.

**Behavior before fix:**
- Lock screen / Dynamic Island count down to 0:00, then keep counting upward (0:01, 0:02, …) until the activity is ended from the app

**Behavior after fix:**
- Countdown reaches 0:00 and freezes on "Done!"
- No upward counting; clear visual signal that the rest interval is complete

---

### Fix: Rest Timer Notification Is Unreliable When Adjusted, Too Easy to Miss

**File changed:** `GymTracker/ActiveWorkoutState.swift`

**Problem:**
Two issues with the rest-complete notification:
1. `adjustTimerEndDate(_:)` updated the Live Activity end date but never re-scheduled the local `UNNotification`. So if the user pulled a 3:00 timer down to 0:15 and locked the phone, the original 3-minute notification would still be pending and nothing would fire at the new 15-second mark.
2. The notification used default `interruptionLevel`, so it could be suppressed by Focus modes and didn't stand out — users reported missing it entirely on a noisy lock screen.

**Fix:**
- In `adjustTimerEndDate(_:)`, added `cancelTimerNotification()` followed by `scheduleTimerNotification(at: newEndDate)` before updating the Live Activity, so any adjustment (drag, +/-15s buttons) replaces the pending notification with one timed to the new end.
- In `scheduleTimerNotification(at:)`, set `content.interruptionLevel = .timeSensitive` so the notification breaks through Focus modes and presents prominently. (Requires the "Time Sensitive Notifications" capability on the GymTracker target in Xcode → Signing & Capabilities.)

**Behavior before fix:**
- Adjust 3:00 timer to 0:15, lock phone → no notification ever arrives (or it arrives at the original 3-minute mark)
- With Focus mode on, the rest-complete notification was often silenced entirely

**Behavior after fix:**
- Adjust to 0:15, lock phone → notification arrives at the 15-second mark
- Notification is marked time-sensitive: breaks through Focus modes and presents prominently on the lock screen

---

### Fix: Rest Timer Frozen on Foreground Re-entry After Timer Expired

**Files changed:** `GymTracker/ActiveWorkoutView.swift`

**Problem:**
If the rest timer ticked to 0 while the app was in the foreground, `RestTimerView` set its internal `doneFired = true` flag and scheduled `onDone()` with a 0.5-second delay. If the user locked the phone during that 0.5s window, the delayed `dismissTimer()` never executed — but `doneFired` was already `true`. When the user later tapped the notification and re-entered the app, `RestTimerView`'s foreground handler checked `!doneFired` (false) and skipped the dismissal. The `.task` loop had also exited because `doneFired` was true. Result: the rest timer overlay was permanently stuck on screen with no way to auto-dismiss; the Skip Rest button technically still worked but the user perceived the screen as frozen.

**Fix:**
Added a dismissal check to `ActiveWorkoutView`'s existing `UIApplication.willEnterForegroundNotification` handler that operates on the source-of-truth `state.timerEndDate` rather than `RestTimerView`'s internal flags. When the app returns to foreground, if `state.timerEndDate` is in the past, `state.dismissTimer()` is called immediately — clearing `restTimerSeconds`/`timerEndDate`, which removes the overlay via the `if let` guard in the parent view. `dismissTimer()` is idempotent so any subsequent dismissal call from `RestTimerView` is a safe no-op.

**Behavior before fix:**
- Let timer run down to last few seconds with app in foreground → lock phone in the 0.5s `doneFired` window → tap notification → rest timer overlay frozen, can't auto-dismiss

**Behavior after fix:**
- Same scenario → tap notification → overlay dismisses immediately on foreground entry, toast shows, workout view returns to normal

---

## 2026-05-23

### Feature: Previous Workout Stats in Active Workout

**Files changed:** `GymTracker/ActiveWorkoutState.swift`, `GymTracker/ContentView.swift`, `GymTracker/ActiveWorkoutView.swift`

**Problem:**
The `PREV` column in each set row always showed a hardcoded `"—"` placeholder. The UI layout was already designed to display the previous session's weight and reps per set, but no historical data was ever fetched or passed to the active workout — the column was purely decorative.

**Fix:**
Added `previousWeight: Double?` and `previousReps: Int?` fields to `ActiveSet`. Updated `ActiveWorkoutState.init` to accept `[WorkoutLog]` and build a per-exercise lookup of the most recent logged sets (iterating logs newest-first, taking the first match per exercise ID). Added a `@Query` for `WorkoutLog` in `ContentView` and passed the result into `ActiveWorkoutState.init` when starting a workout. Updated `SetRow` to display `"<weight>×<reps>"` (e.g. `"80×10"`) when previous data exists, or `"—"` when the exercise has never been logged.

**Behavior before fix:**
- Start any workout → PREV column shows `"—"` for every set regardless of history

**Behavior after fix:**
- Start a workout after completing a previous session → PREV column shows the last logged weight and reps for each set (e.g. `"80×10"`, `"82.5×8"`)
- Exercises with no prior log still show `"—"`
- Alternative/swap exercises each look up their own history independently

---

### Feature: Alternative Exercises (Swipeable Cards in Active Workout)

**Files changed:** `GymTracker/Models.swift`, `GymTracker/TemplatesView.swift`, `GymTracker/ActiveWorkoutState.swift`, `GymTracker/ActiveWorkoutView.swift`, `GymTracker/ContentView.swift`

**Problem:**
Each template exercise mapped to exactly one exercise — if the machine you wanted was taken, you had to abandon the workout or rebuild it from scratch. There was no way to pre-configure fallback exercises or switch mid-workout without losing tracked sets.

**Fix:**
Added a full alternative-exercise system: exercises in a template can carry a list of alternative exercises, and the active workout renders each primary+alternatives group as a horizontally-swipeable card stack.

*Data model (`Models.swift`):*
Added `alternatives: [String] = []` to `TemplateExercise`. The `[String]` attribute is additive with a default value so existing stores load without a `SchemaMigrationPlan`.

*Template editor (`TemplatesView.swift`):*
Extended `EditableExercise` with `var alternatives: [String]`. Each `EditableExerciseCard` now shows an "Alternatives" section: existing alts appear as dismissible chips and a "+ Add Alternative" button opens `ExercisePickerView` configured to exclude the primary exercise and any already-chosen alts. `hasUnsavedChanges` now compares alternatives arrays alongside name and exercise list. Init/save plumbing copies alternatives to and from the `TemplateExercise` model.

*Active workout state (`ActiveWorkoutState.swift`):*
Introduced `ActiveExerciseVariant` (a variant-scoped sibling of the old flat exercise) and reshaped `ActiveExercise` to hold `[ActiveExerciseVariant]` plus a `currentVariantIndex`. Each variant gets an independent clone of the primary's set targets at workout-start, so set progress is tracked separately per alternative. All mutating actions (`completeSet`, `uncompleteSet`, `addSet`, `deleteSet`, `updateWeight`, `updateReps`, `updateNotes`) now accept a `variantIndex` parameter. `buildLog()` iterates over all variants and emits one `LogExercise` per variant that has at least one done set, so mid-workout swaps appear as adjacent log entries with correct attribution. `doneSets`/`totalSets`/`progress` sum across all variants.

*Active workout UI (`ActiveWorkoutView.swift`):*
`ExerciseCard` was rewritten to use a `TabView` in `.page` style bound to `exercise.currentVariantIndex`. Each tab renders the variant's header, set rows, "+ Add Set", and notes. When an exercise has alternatives, the card header shows page-dot indicators and a stack-badge button; tapping the badge opens a `.confirmationDialog` listing all variant names for direct jump navigation. The TabView uses a fixed frame derived from the largest variant's set count so it lays out correctly inside `LazyVStack`. The exercise picker's `exclude` list was expanded to cover all variant IDs across all exercises so already-present alternatives can't be added again mid-workout.

*Content view (`ContentView.swift`):*
Updated `finishWorkout` to read the primary variant (index 0) when syncing notes back to the template, since `ActiveExercise` no longer has a flat `exerciseId`/`notes` field.

**Behavior before fix:**
- Template editor: one exercise per slot, no way to pre-set fallbacks
- Active workout: no way to swap exercises; one card per exercise with no swipe affordance

**Behavior after fix:**
- Template editor: each exercise card shows an "Alternatives" section with dismissible chips and "+ Add Alternative"; alternatives persist when the template is saved
- Active workout: exercises with alternatives render as swipeable pages; page dots and a stack badge appear in the header; tapping the badge opens an action sheet for direct selection
- Each alternative tracks its own set completion independently; swiping to an alt shows a fresh set list
- Finishing a workout logs all work done — primary and alternative sets each appear as separate, correctly-attributed entries in the workout log
- Exercises without alternatives render identically to before (no page dots, no swipe affordance)

---

### Feature: Uncheck Completed Sets and Edit Weight/Reps After Completion

**Files changed:** `GymTracker/ActiveWorkoutState.swift`, `GymTracker/ActiveWorkoutView.swift`

**Problem:**
Once a set was marked done, the completion circle was disabled (could not be re-tapped) and both the weight and reps fields were also disabled. To correct an entry the user had to uncheck, edit, then recheck — re-triggering the rest timer and sound on every correction.

**Fix:**
Added `uncompleteSet(exIndex:variantIndex:setIndex:)` to `ActiveWorkoutState` which flips `isDone` back to `false` with no side effects (no sound, no timer). The completion circle button now toggles: tapping a done set calls `uncompleteSet`, tapping an undone set calls `completeSet` as before. Removed `.disabled(set.isDone)` from both the weight and reps TextFields so they are always editable regardless of completion state — the green styling remains as a visual indicator that the set is checked.

**Behavior before fix:**
- Mark set done → weight/reps fields lock; circle can't be re-tapped
- To fix a mistake: uncheck → edit → recheck (rest timer and sound fire again on recheck)

**Behavior after fix:**
- Mark set done → weight/reps fields remain editable; tap green circle to uncheck with no sound or timer
- Edit weight or reps directly on a completed set without touching the completion state

---

## 2026-05-30

### Feature: Edit Per-Exercise Rest Timer During an Active Workout

**Files changed:** `GymTracker/ActiveWorkoutState.swift`, `GymTracker/ActiveWorkoutView.swift`

**Problem:**
During a live workout, each exercise card showed its rest duration as static text (`Rest 90s`). The only mid-workout control was the `±15s` buttons in `RestTimerView`, which nudge the *currently-running* countdown but never change the exercise's stored `restSeconds`. So there was no way to change an exercise's default rest once a session was underway, and exercises added mid-workout were hardcoded to 90s with no way to set them. (Editing rest per exercise was only possible up-front in the template editor.)

**Fix:**
- *State (`ActiveWorkoutState.swift`):* Added `timerExerciseId: UUID?` to record which exercise owns the active countdown (set in `completeSet`, cleared in `dismissTimer`). Added `updateRestSeconds(exIndex:to:)` which clamps the value to 15…600s (step 15), writes it to the exercise, and — if that exercise's timer is live — shifts the running countdown by the same delta through the existing `adjustTimerEndDate(_:)`, keeping the local notification and Live Activity in sync.
- *UI (`ActiveWorkoutView.swift`):* `ExerciseCard` gained an `onRestChange: (Int) -> Void` callback wired to `state.updateRestSeconds`. The `Rest 90s` text in the card header is now a tappable orange button (timer + chevron icons) that opens a `.popover` containing a new private `RestStepper` view with `−15s` / `+15s` buttons (disabled at the 15s/600s bounds) and a live `Fmt.duration` readout. Because `exercise` is an `@Binding`, the label and popover update instantly.

**Behavior before fix:**
- Active workout: rest shown as static `Rest 90s`; no way to change an exercise's default rest mid-session
- Exercises added during a workout were stuck at 90s rest

**Behavior after fix:**
- Tap `Rest 90s` on any exercise card → popover with `−15s` / `+15s` steppers; value clamps at 15s and 600s
- Changing rest while that exercise's timer is counting down shifts the live countdown (and its notification / Live Activity) to match
- Changing a different exercise's rest leaves a running timer untouched
- Exercises added mid-workout are now editable via the same popover

---

### Feature: Minimize an Active Workout to a Mini-Bar (Without Cancelling)

**Files changed:** `GymTracker/ContentView.swift`, `GymTracker/ActiveWorkoutView.swift`

**Problem:**
The active workout was all-or-nothing: `ContentView` rendered *either* the full-screen `ActiveWorkoutView` *or* the tab bar — they were mutually exclusive. While a workout was running there was no way to peek at Home, Templates, History, or Settings without discarding the session.

**Fix:**
- *Presentation (`ContentView.swift`):* The `TabView` is now always mounted. The full `ActiveWorkoutView` is presented on top via `.fullScreenCover` (its native vertical slide reads as up = open / down = minimize). A new `MiniWorkoutBar` is pinned above the tab bar with `.safeAreaInset(edge: .bottom)` whenever a workout is active but not expanded. Added `showFullWorkout` state; `startWorkout` opens the cover, `finishWorkout`/discard dismiss it and clear the workout, and an `onMinimize` closure just dismisses the cover while keeping the workout alive. The workout's `ActiveWorkoutState` (and its elapsed `Timer`) lives in `ContentView` `@State`, so minimizing is purely a presentation change — nothing is torn down.
- *Mini-bar (`ContentView.swift`):* `MiniWorkoutBar` shows the template name + live elapsed time, tappable anywhere to re-expand. When a rest timer is running it swaps the elapsed line for a live rest countdown (`TimelineView(.periodic)`), and calls the idempotent `state.dismissTimer()` when the countdown hits 0 so a stale `0:00` isn't shown on re-expand.
- *Minimize affordances (`ActiveWorkoutView.swift`):* Added an `onMinimize` closure, a grab-handle capsule at the top, a chevron-down minimize button in the header, and a downward drag-to-minimize gesture scoped to the header (which sits above the scroll view, so it doesn't fight scrolling).

**Behavior before fix:**
- Starting a workout took over the whole screen; the only way back to the tabs was to finish or discard

**Behavior after fix:**
- Swipe down on the header (or tap the chevron-down button) → workout collapses to a mini-bar above the tab bar
- All tabs are usable while minimized; the mini-bar persists across tabs and keeps counting elapsed time live
- Tap the mini-bar → re-expands the exact same workout with all sets/state intact
- A running rest timer shows its live countdown in the mini-bar; notifications / Live Activity continue as before

---

### Improvement: Easy Keyboard Dismissal (Active Workout + Template Editor)

**Files changed:** `GymTracker/Extensions.swift`, `GymTracker/ActiveWorkoutView.swift`, `GymTracker/TemplatesView.swift`

**Problem:**
The weight and reps fields use `.decimalPad` / `.numberPad` keyboards, which have no Return/Done key. There was no way to dismiss the keyboard short of tapping another field or doing a large swipe-down — which had also started conflicting with the new minimize gesture. The same numeric-keypad fields in the template editor (rest, weight, reps) had the identical problem.

**Fix:**
- *Helper (`Extensions.swift`):* Added a `UIApplication.endEditing()` helper (resigns first responder) and a reusable `.keyboardDoneButton()` view modifier that adds a **Done** button on a `ToolbarItemGroup(placement: .keyboard)` bar directly above the keyboard.
- *Active workout (`ActiveWorkoutView.swift`):* Applied `.keyboardDoneButton()` to the view root so the Done bar appears for every field (reps, weight, notes, kg↔lb converter), and added `.scrollDismissesKeyboard(.immediately)` to the workout scroll view so a small scroll flick also dismisses the keyboard.
- *Template editor (`TemplatesView.swift`):* Applied the same `.keyboardDoneButton()` and `.scrollDismissesKeyboard(.immediately)` to `TemplateEditorView`, covering its rest / weight / reps fields.

**Behavior before fix:**
- Enter a rep count → keyboard stays up with no obvious way to close it; required a long swipe to collapse

**Behavior after fix:**
- A **Done** button sits above the keyboard — one tap dismisses it (active workout *and* template editor)
- Any scroll of the list dismisses the keyboard immediately
- No more accidental workout-minimize when trying to close the keyboard

---

### Feature: Workout Template Rotation with "Next Up" Suggestion on Home

**Files changed:** `GymTracker/Models.swift`, `GymTracker/TemplatesView.swift`, `GymTracker/ContentView.swift`

**Problem:**
Many users run a fixed cycle of a few main templates (e.g. Push → Pull → Legs) while keeping other one-off templates (Cardio, Mobility) on the side. The app had no concept of order: the Home "Quick Start" simply listed every template by creation date, so there was no answer to "which workout am I supposed to do next?" The user had to remember where they were in their rotation each session.

**Fix:**
Added a curated, ordered **rotation** that a user opts templates into, and surfaced the next template on the Home screen based on workout history.

*Data model (`Models.swift`):*
Added `rotationOrder: Int = 0` to `WorkoutTemplate` (`0` = not in rotation, `1+` = position in the cycle) plus an `isInRotation` computed flag. The property is additive with a default, so existing stores load without a `SchemaMigrationPlan`.

*Templates screen (`TemplatesView.swift`):*
Each `TemplateCard` gained a rotation pill/menu — labeled "Not in rotation" or "Rotation N" — backed by a `Picker` offering **None** or **Position 1…N**. `TemplatesView` passes the current `rotationCount` and a `setRotation(_:to:)` callback. `setRotation` inserts the template at the chosen 1-based slot and **renumbers the whole rotation contiguously**, so positions stay unique and gap-free after any add/move/remove. The card list `@Query` stays sorted by `createdAt` (display order is independent of rotation order).

*Home screen (`ContentView.swift`):*
`HomeView` derives three values from its existing `templates` and `logs` queries: `rotation` (in-rotation templates sorted by `rotationOrder` then `createdAt`), `otherTemplates`, and `nextTemplate`. `nextTemplate` finds the most recent `WorkoutLog` whose `templateId` is in the rotation, returns the following template (wrapping at the end), and falls back to the first in the cycle when there is no rotation history — non-rotation workouts are ignored so a one-off Cardio session doesn't reset the cycle. `quickStart` was rewritten into three sections: a prominent fully-orange **Next Up** card, a **Rotation** list in order, and an **Other Templates** list (non-rotation templates, still quick-startable). When nothing is in the rotation, the others list keeps the original "Quick Start" header so behavior degrades cleanly. The rotation/other rows reuse the same `.cardStyle()` treatment as the Recent Workouts entries (bold name, secondary count line, muted exercise list, small orange play accent) so they flow with the rest of the screen. The Home "Recent Workouts" section was also trimmed from the last 3 entries to just the most recent one.

**Behavior before fix:**
- Home Quick Start listed up to 4 templates by creation date with no order or "next" concept
- No way to mark which templates form a cycle or which one comes next

**Behavior after fix:**
- On the Templates screen, assign positions 1/2/3… to the templates that form your cycle; leave others as "Not in rotation"
- Home shows a standout **Next Up** card for the next template in the cycle, the full rotation in order below it, then any other templates
- Completing a rotation workout advances Next Up to the following template; after the last it wraps back to the first
- Completing a non-rotation workout leaves Next Up where the last rotation workout left it
- With no rotation set up, Home behaves like before (single "Quick Start" list)
- Recent Workouts now shows only the most recent session

---

### Feature: Add Alternate Exercise Mid-Workout (persisted to the template)

**Files changed:** `GymTracker/ActiveWorkoutState.swift`, `GymTracker/ActiveWorkoutView.swift`

**Problem:**
Alternate exercises (swipeable fallbacks on an exercise card) could only be configured up-front in the template editor. If a machine was taken mid-session, there was no way to add a new alternate on the fly — you were stuck with whatever was pre-configured.

**Fix:**
Added an "add alternate" button to the top-right corner of every exercise card in the active workout, and made the new alternate save permanently to the template.

*State (`ActiveWorkoutState.swift`):*
Added `addAlternate(exIndex:info:)`, which appends a new `ActiveExerciseVariant` to the exercise and sets `currentVariantIndex` to it (auto-switching the card to the new alternate so the user can log it immediately). It mirrors how `init` builds alternative variants.

*UI + persistence (`ActiveWorkoutView.swift`):*
`ExerciseCard` gained an always-visible top-right `plus.rectangle.on.rectangle` button (styled like the existing swap badge) wired to a new `onAddAlternate` closure. The parent presents a per-exercise `ExercisePickerView` via `.sheet(item:)` (keyed by a small `AltTarget` wrapper), excluding the exercise's current variant IDs so duplicates can't be added. `addAlternateAndPersist(exIndex:info:)` adds the variant in-memory and — when the exercise maps to a `TemplateExercise` (matched by primary `exerciseId`, the same pattern as `finishWorkout`) — appends the alternate's ID to `te.alternatives` and saves, so it's there next session. Exercises added mid-workout (not part of the template) get a session-only alternate, since there's nothing to persist to.

**Behavior before fix:**
- Alternates could only be set up in the template editor; no mid-workout way to add one

**Behavior after fix:**
- Every exercise card shows a top-right "add alternate" button during a workout
- Tapping it opens the exercise picker (excluding the current variants); choosing one adds it and immediately swipes the card to the new alternate
- For template-backed exercises the alternate is saved to the template permanently; for mid-workout-added exercises it's session-only

---

### Feature: Per-Alternative Weight & Reps (own targets instead of inheriting the primary)

**Files changed:** `GymTracker/Models.swift`, `GymTracker/TemplatesView.swift`, `GymTracker/ActiveWorkoutState.swift`, `GymTracker/ContentView.swift`

**Problem:**
Alternate exercises were stored as just a list of exercise IDs (`TemplateExercise.alternatives: [String]`) with no set data of their own. At workout start every alternate cloned the **primary's** weight/reps, so an alternate that's naturally heavier/lighter (e.g. dumbbell vs. barbell) always showed the wrong targets, with no way to give it its own.

**Fix:**
Gave each alternate its own persisted set targets (weight/reps), settable in the template editor and auto-captured for alternates added mid-workout. Each alternate mirrors the primary's **set count** but carries its own values.

*Data model (`Models.swift`):*
Added a new `@Model TemplateAltSet` (`altExerciseId`, `targetWeight`, `targetReps`, `sortIndex`, back-ref to `TemplateExercise`) and an `altSets` cascade relationship + `altSetsFor(_:)` helper on `TemplateExercise`. Additive (new model + to-many relationship with empty default) → existing stores migrate without a `SchemaMigrationPlan`. The `alternatives: [String]` list is kept for ordered membership.

*Template editor (`TemplatesView.swift`):*
`EditableExercise.alternatives` changed from `[String]` to `[EditableAlternative]` (each carrying its own `sets`). The Alternatives section was redesigned from chips into sub-cards, each with its own per-set weight/reps fields (`AltTargetField`, a string-backed field that shows blank when the value is 0). New alternates start blank; an `onChange(of: exercise.sets.count)` keeps every alternate's set count locked to the primary. Loading an existing template reads stored `altSets`; legacy alternates with none pre-fill from the primary's values so opening + saving stays a no-op. `save()` writes both the `[String]` membership and the `TemplateAltSet` rows; `hasUnsavedChanges` compares alternate membership by `exerciseId`.

*Active workout (`ActiveWorkoutState.swift`):*
`init` now builds each alternate variant from its own stored `altSets` (per set index, count = primary's), falling back to the primary's values for legacy alternates with none. `addAlternate` (mid-workout) now creates **blank** (0/0) sets matching the primary's count instead of cloning the primary's weights.

*Finish (`ContentView.swift`):*
`finishWorkout` now persists each alternate's entered weight/reps into the template as `TemplateAltSet` rows — but **only** for alternates that have no stored sets yet (i.e. added mid-workout). Editor-defined alternates are never overwritten by a workout (consistent with how the primary's template targets aren't auto-updated).

**Behavior before fix:**
- Alternates always inherited the primary's weight/reps at workout start; no way to give them their own

**Behavior after fix:**
- Template editor: each alternate shows its own set rows (matching the primary's count) with editable weight/reps; new ones start blank
- During a workout, swiping to an alternate shows its own targets, not the primary's
- An alternate added mid-workout starts blank; the weight/reps you enter are saved to the template when you finish, so it's remembered next time
- Existing/legacy alternates keep their current effective behavior (fall back to the primary) until you give them their own values
