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
