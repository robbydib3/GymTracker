// Claude Code edit test
// Hello I'm Claude
import ActivityKit
import Foundation
import UIKit
import Observation
import SwiftData
import UserNotifications

// MARK: - Value types (in-memory only, never persisted)

struct ActiveSet: Identifiable {
    var id    = UUID()
    var weight: Double
    var reps:   Int
    var isDone  = false
    var previousWeight: Double? = nil
    var previousReps:   Int?    = nil
}

struct ActiveExerciseVariant: Identifiable {
    var id           = UUID()
    var exerciseId:    String
    var exerciseName:  String
    var sets:         [ActiveSet]
    var notes:         String = ""

    var allDone: Bool { !sets.isEmpty && sets.allSatisfy(\.isDone) }
    var hasAnyDone: Bool { sets.contains(where: \.isDone) }
}

struct ActiveExercise: Identifiable {
    var id           = UUID()
    var restSeconds:   Int
    var variants:     [ActiveExerciseVariant]
    var currentVariantIndex: Int = 0

    var current: ActiveExerciseVariant {
        get { variants[currentVariantIndex] }
        set { variants[currentVariantIndex] = newValue }
    }

    var allDone: Bool { variants.contains(where: \.allDone) }
}

// MARK: - Observable state

@Observable
final class ActiveWorkoutState {

    // Workout data
    var exercises: [ActiveExercise]
    let template:   WorkoutTemplate

    // UI state
    var elapsedSeconds    = 0
    var restTimerSeconds: Int?   // non-nil while rest timer is showing
    var timerEndDate:     Date?  // absolute end time; source of truth for background-safe countdown
    var timerExerciseId:  UUID?  // exercise whose rest timer is currently showing
    var isTimerMinimized  = false
    var showToast         = false
    private var _currentActivity: AnyObject?  // type-erased Activity<RestTimerAttributes>
    var showExercisePicker = false

    let startedAt = Date()
    private var elapsedTimer: Timer?

    // MARK: Init

    init(template: WorkoutTemplate, logs: [WorkoutLog] = []) {
        self.template = template

        // Build lookup: exerciseId → sets from the most-recent log containing it
        var prevSets: [String: [LogSet]] = [:]
        for log in logs.reversed() {
            for ex in log.exercises {
                if prevSets[ex.exerciseId] == nil {
                    prevSets[ex.exerciseId] = ex.sortedSets
                }
            }
        }

        self.exercises = template.sortedExercises.map { te in
            let templateSets = te.sortedSets
            let allIds = [te.exerciseId] + te.alternatives
            let variants = allIds.enumerated().map { idx, id in
                let prior = prevSets[id] ?? []
                // Alternatives use their own stored sets when present; otherwise
                // (primary, or a legacy alternative with none) fall back to the
                // primary's targets. Set count always matches the primary.
                let ownAltSets = idx == 0 ? [] : te.altSetsFor(id)
                let variantSets = templateSets.enumerated().map { setIdx, ts in
                    let prev = prior.indices.contains(setIdx) ? prior[setIdx] : nil
                    let weight: Double
                    let reps:   Int
                    if idx == 0 || ownAltSets.isEmpty {
                        weight = ts.targetWeight
                        reps   = ts.targetReps
                    } else {
                        let a = ownAltSets.indices.contains(setIdx) ? ownAltSets[setIdx] : nil
                        weight = a?.targetWeight ?? 0
                        reps   = a?.targetReps   ?? 0
                    }
                    return ActiveSet(
                        weight:         weight,
                        reps:           reps,
                        previousWeight: prev?.weight,
                        previousReps:   prev?.reps
                    )
                }
                return ActiveExerciseVariant(
                    exerciseId:   id,
                    exerciseName: ExerciseData.name(for: id),
                    sets:         variantSets,
                    notes:        idx == 0 ? te.notes : ""
                )
            }
            return ActiveExercise(restSeconds: te.restSeconds, variants: variants)
        }
        startElapsedTimer()
    }

    // MARK: - Computed

    var doneSets:  Int {
        exercises.flatMap(\.variants).flatMap(\.sets).filter(\.isDone).count
    }
    var totalSets: Int {
        exercises.map { $0.current.sets.count }.reduce(0, +)
    }
    var progress:  Double { totalSets > 0 ? min(1.0, Double(doneSets) / Double(totalSets)) : 0 }

    // MARK: - Set actions

    func uncompleteSet(exIndex: Int, variantIndex: Int, setIndex: Int) {
        exercises[exIndex].variants[variantIndex].sets[setIndex].isDone = false
    }

    func completeSet(exIndex: Int, variantIndex: Int, setIndex: Int) {
        exercises[exIndex].variants[variantIndex].sets[setIndex].isDone = true
        AudioManager.shared.setDone()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let rest          = exercises[exIndex].restSeconds
        restTimerSeconds  = rest
        let end           = Date().addingTimeInterval(Double(rest))
        timerEndDate      = end
        timerExerciseId   = exercises[exIndex].id
        isTimerMinimized  = false
        scheduleTimerNotification(at: end)
        if #available(iOS 16.2, *) {
            let name = exercises[exIndex].variants[variantIndex].exerciseName
            startLiveActivity(exerciseName: name, endDate: end, totalSeconds: rest)
        }
    }

    func updateWeight(exIndex: Int, variantIndex: Int, setIndex: Int, to value: Double) {
        exercises[exIndex].variants[variantIndex].sets[setIndex].weight = value
    }

    func updateReps(exIndex: Int, variantIndex: Int, setIndex: Int, to value: Int) {
        exercises[exIndex].variants[variantIndex].sets[setIndex].reps = value
    }

    func addSet(exIndex: Int, variantIndex: Int) {
        let last = exercises[exIndex].variants[variantIndex].sets.last
        exercises[exIndex].variants[variantIndex].sets.append(
            ActiveSet(weight: last?.weight ?? 0, reps: last?.reps ?? 10)
        )
    }

    func deleteSet(exIndex: Int, variantIndex: Int, setIndex: Int) {
        guard exercises[exIndex].variants[variantIndex].sets.count > 1 else { return }
        exercises[exIndex].variants[variantIndex].sets.remove(at: setIndex)
    }

    func updateNotes(exIndex: Int, variantIndex: Int, to value: String) {
        exercises[exIndex].variants[variantIndex].notes = value
    }

    /// Adds a new alternate variant to an exercise mid-workout and switches to it.
    /// Sets start blank (0/0) — the user fills them in; matches the primary's count.
    /// Entered values are persisted to the template's altSets when the workout finishes.
    func addAlternate(exIndex: Int, info: ExerciseInfo) {
        let count = max(1, exercises[exIndex].variants.first?.sets.count ?? 1)
        let newSets = (0..<count).map { _ in ActiveSet(weight: 0, reps: 0) }
        exercises[exIndex].variants.append(
            ActiveExerciseVariant(exerciseId: info.id, exerciseName: info.name, sets: newSets)
        )
        exercises[exIndex].currentVariantIndex = exercises[exIndex].variants.count - 1
    }

    func addExercise(_ info: ExerciseInfo) {
        exercises.append(ActiveExercise(
            restSeconds: 90,
            variants:    [
                ActiveExerciseVariant(
                    exerciseId:   info.id,
                    exerciseName: info.name,
                    sets:         [ActiveSet(weight: 0, reps: 10)]
                )
            ]
        ))
    }

    /// Change an exercise's rest duration mid-workout (step 15s, clamped 15…600s).
    /// If the live countdown belongs to this exercise, shift it by the same delta.
    func updateRestSeconds(exIndex: Int, to newValue: Int) {
        let clamped = max(15, min(600, newValue))
        let old = exercises[exIndex].restSeconds
        guard clamped != old else { return }
        exercises[exIndex].restSeconds = clamped

        guard timerExerciseId == exercises[exIndex].id,
              let end = timerEndDate, let total = restTimerSeconds else { return }
        restTimerSeconds = max(1, total + (clamped - old))
        adjustTimerEndDate(end.addingTimeInterval(Double(clamped - old)))
    }

    func dismissTimer() {
        cancelTimerNotification()
        if #available(iOS 16.2, *) { endLiveActivity() }
        restTimerSeconds = nil
        timerEndDate     = nil
        timerExerciseId  = nil
        isTimerMinimized = false
        showToast        = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.showToast = false
        }
    }

    // MARK: - Build log for persistence
    //
    // Creates the SwiftData object graph. Caller must insert the returned
    // WorkoutLog into a ModelContext; SwiftData cascades to children.

    func buildLog() -> WorkoutLog {
        let log = WorkoutLog(
            templateId:      template.id,
            templateName:    template.name,
            startedAt:       startedAt,
            completedAt:     Date(),
            durationSeconds: elapsedSeconds
        )

        var sortIndex = 0
        for ex in exercises {
            for variant in ex.variants {
                let completedSets = variant.sets.filter(\.isDone)
                guard !completedSets.isEmpty else { continue }

                let logEx = LogExercise(
                    exerciseId:   variant.exerciseId,
                    exerciseName: variant.exerciseName,
                    notes:        variant.notes,
                    sortIndex:    sortIndex
                )
                log.exercises.append(logEx)
                sortIndex += 1

                for (j, s) in completedSets.enumerated() {
                    logEx.sets.append(LogSet(weight: s.weight, reps: s.reps, sortIndex: j))
                }
            }
        }

        return log
    }

    // MARK: - Notifications

    private func scheduleTimerNotification(at endDate: Date) {
        let content                  = UNMutableNotificationContent()
        content.title                = "Rest Complete"
        content.body                 = "Time to start your next set!"
        content.sound                = .default
        content.interruptionLevel    = .timeSensitive
        let delay                    = max(1, endDate.timeIntervalSinceNow)
        let trigger                  = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        let request                  = UNNotificationRequest(identifier: "rest-timer", content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }

    private func cancelTimerNotification() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ["rest-timer"])
    }

    // MARK: - Live Activity (iOS 16.2+)

    func adjustTimerEndDate(_ newEndDate: Date) {
        timerEndDate = newEndDate
        cancelTimerNotification()
        scheduleTimerNotification(at: newEndDate)
        if #available(iOS 16.2, *) {
            updateLiveActivity(endDate: newEndDate, totalSeconds: restTimerSeconds ?? 60)
        }
    }

    @available(iOS 16.2, *)
    private func startLiveActivity(exerciseName: String, endDate: Date, totalSeconds: Int) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        if let old = _currentActivity as? Activity<RestTimerAttributes> {
            Task { await old.end(nil, dismissalPolicy: .immediate) }
        }
        let attrs   = RestTimerAttributes(exerciseName: exerciseName)
        let state   = RestTimerAttributes.ContentState(endDate: endDate, totalSeconds: totalSeconds)
        let content = ActivityContent(state: state, staleDate: endDate.addingTimeInterval(10))
        do {
            _currentActivity = try Activity<RestTimerAttributes>.request(
                attributes: attrs, content: content, pushType: nil
            )
        } catch { }
    }

    @available(iOS 16.2, *)
    private func updateLiveActivity(endDate: Date, totalSeconds: Int) {
        guard let activity = _currentActivity as? Activity<RestTimerAttributes> else { return }
        let state   = RestTimerAttributes.ContentState(endDate: endDate, totalSeconds: totalSeconds)
        let content = ActivityContent(state: state, staleDate: endDate.addingTimeInterval(10))
        Task { await activity.update(content) }
    }

    @available(iOS 16.2, *)
    private func endLiveActivity() {
        guard let activity = _currentActivity as? Activity<RestTimerAttributes> else { return }
        _currentActivity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    // MARK: - Cleanup

    func stop() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        if #available(iOS 16.2, *) { endLiveActivity() }
    }

    private func startElapsedTimer() {
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.elapsedSeconds = Int(Date().timeIntervalSince(self.startedAt))
        }
    }
}
