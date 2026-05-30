import SwiftUI
import SwiftData

struct ActiveWorkoutView: View {
    @Bindable var state: ActiveWorkoutState
    let onFinish: () -> Void
    let onDiscard: () -> Void
    let onMinimize: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Query private var customExercises: [CustomExercise]
    @AppStorage("gym_unit") private var unit = "kg"

    @State private var showDiscardAlert   = false
    @State private var showConverter      = false
    @State private var converterInput     = ""
    @State private var converterFromKg    = true
    @State private var addAltTarget: AltTarget?

    private struct AltTarget: Identifiable { let id = UUID(); let exIndex: Int }

    var body: some View {
        ZStack(alignment: .top) {
            Color.appBackground.ignoresSafeArea()

            VStack(spacing: 0) {
                grabHandle
                header
                progressBar
                converterBar
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(state.exercises.indices, id: \.self) { i in
                            ExerciseCard(
                                exercise:        $state.exercises[i],
                                unit:            unit,
                                onCompleteSet:   { vi, j in state.completeSet(exIndex: i, variantIndex: vi, setIndex: j) },
                                onUncompleteSet: { vi, j in state.uncompleteSet(exIndex: i, variantIndex: vi, setIndex: j) },
                                onAddSet:        { vi    in state.addSet(exIndex: i, variantIndex: vi) },
                                onDeleteSet:     { vi, j in state.deleteSet(exIndex: i, variantIndex: vi, setIndex: j) },
                                onRestChange:    { sec   in state.updateRestSeconds(exIndex: i, to: sec) },
                                onAddAlternate:  { addAltTarget = AltTarget(exIndex: i) }
                            )
                        }

                        ghostButton("+ Add Exercise") { state.showExercisePicker = true }

                        Button("Discard Workout") { showDiscardAlert = true }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.cardBackground)
                            .foregroundStyle(Color.destructiveRed)
                            .fontWeight(.semibold)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.destructiveRed.opacity(0.4), lineWidth: 1))
                    }
                    .padding()
                    .padding(.bottom, 20)
                }
                .scrollDismissesKeyboard(.immediately)
            }

            // Toast
            if state.showToast {
                VStack {
                    Spacer()
                    Text("✓ Rest done — start your next set!")
                        .fontWeight(.bold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(Color.completedGreen)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .shadow(radius: 8)
                        .padding(.bottom, 40)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
        }
        // Rest timer overlay
        .overlay {
            if let totalSec = state.restTimerSeconds, let endDate = state.timerEndDate {
                RestTimerView(
                    totalSeconds: totalSec,
                    endDate:      endDate,
                    isMinimized:  $state.isTimerMinimized,
                    onDone:       { state.dismissTimer() },
                    onAdjust:     { state.adjustTimerEndDate($0) }
                )
                .transition(.opacity)
            }
        }
        // Exercise picker sheet
        .sheet(isPresented: $state.showExercisePicker) {
            ExercisePickerView(
                customExercises: customExercises.map(\.asExerciseInfo),
                exclude:         state.exercises.flatMap { $0.variants.map(\.exerciseId) },
                onSelect: { info in
                    state.addExercise(info)
                },
                onAddCustom: { name, category in
                    let ex = CustomExercise(name: name, category: category)
                    modelContext.insert(ex)
                    ExerciseData.register(ex.asExerciseInfo)
                    state.addExercise(ex.asExerciseInfo)
                }
            )
        }
        // Add-alternate picker sheet (scoped to one exercise)
        .sheet(item: $addAltTarget) { target in
            ExercisePickerView(
                customExercises: customExercises.map(\.asExerciseInfo),
                exclude:         state.exercises[target.exIndex].variants.map(\.exerciseId),
                onSelect: { info in
                    addAlternateAndPersist(exIndex: target.exIndex, info: info)
                },
                onAddCustom: { name, category in
                    let ex = CustomExercise(name: name, category: category)
                    modelContext.insert(ex)
                    ExerciseData.register(ex.asExerciseInfo)
                    addAlternateAndPersist(exIndex: target.exIndex, info: ex.asExerciseInfo)
                }
            )
        }
        .alert("Discard Workout?", isPresented: $showDiscardAlert) {
            Button("Discard", role: .destructive) { onDiscard() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All progress for this session will be lost.")
        }
        .keyboardDoneButton()
        .onAppear  { UIApplication.shared.isIdleTimerDisabled = true  }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            state.elapsedSeconds = Int(Date().timeIntervalSince(state.startedAt))
            if let end = state.timerEndDate, end <= Date() {
                state.dismissTimer()
            }
        }
    }

    // Adds the alternate in-memory (auto-switches) and, when the exercise came
    // from the template, persists it to that TemplateExercise permanently.
    private func addAlternateAndPersist(exIndex: Int, info: ExerciseInfo) {
        let primaryId = state.exercises[exIndex].variants.first?.exerciseId
        state.addAlternate(exIndex: exIndex, info: info)
        if let te = state.template.exercises.first(where: { $0.exerciseId == primaryId }),
           !te.alternatives.contains(info.id) {
            te.alternatives.append(info.id)
            try? modelContext.save()
        }
    }

    // MARK: - Converter

    private var converterBar: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showConverter.toggle() }
            } label: {
                HStack {
                    Image(systemName: "scalemass")
                        .foregroundStyle(Color.gymOrange)
                    Text("Convert kg ↔ lb")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.textSecondary)
                    Spacer()
                    Image(systemName: showConverter ? "chevron.up" : "chevron.down")
                        .font(.caption)
                        .foregroundStyle(Color.textMuted)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            if showConverter {
                VStack(spacing: 10) {
                    Picker("", selection: $converterFromKg) {
                        Text("KG → LB").tag(true)
                        Text("LB → KG").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)

                    HStack {
                        TextField("Enter \(converterFromKg ? "kg" : "lb")", text: $converterInput)
                            .keyboardType(.decimalPad)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 120)
                        Image(systemName: "arrow.right")
                            .foregroundStyle(Color.textMuted)
                        Text(converterResult)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.gymOrange)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Divider()
        }
        .background(Color.cardBackground)
    }

    private var converterResult: String {
        guard let value = Double(converterInput), value > 0 else { return "—" }
        let converted = converterFromKg ? value * 2.20462 : value / 2.20462
        let unit = converterFromKg ? "lb" : "kg"
        return String(format: "%.1f \(unit)", converted)
    }

    // MARK: - Header

    private var grabHandle: some View {
        Capsule()
            .fill(Color.textMuted.opacity(0.4))
            .frame(width: 40, height: 5)
            .padding(.top, 8)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity)
            .background(Color.cardBackground)
            .contentShape(Rectangle())
            .gesture(minimizeDrag)
            .accessibilityLabel("Minimize workout")
    }

    private var minimizeDrag: some Gesture {
        DragGesture(minimumDistance: 20)
            .onEnded { v in
                if v.translation.height > 60, v.translation.height > abs(v.translation.width) {
                    onMinimize()
                }
            }
    }

    private var header: some View {
        HStack(alignment: .center) {
            Button(action: onMinimize) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.textSecondary)
                    .padding(8)
                    .background(Color.inputBackground)
                    .clipShape(Circle())
            }
            .accessibilityLabel("Minimize workout")

            VStack(alignment: .leading, spacing: 2) {
                Text(state.template.name)
                    .fontWeight(.heavy)
                    .font(.headline)
                    .foregroundStyle(Color.textPrimary)
                Text("\(Fmt.duration(state.elapsedSeconds)) · \(state.doneSets)/\(state.totalSets) sets")
                    .font(.caption)
                    .foregroundStyle(Color.textSecondary)
            }
            Spacer()
            HStack(spacing: 8) {
                Button("Discard") { showDiscardAlert = true }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.inputBackground)
                    .foregroundStyle(Color.textSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                Button("Finish") { finishWorkout() }
                    .font(.subheadline.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.completedGreen)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
        .background(Color.cardBackground)
        .overlay(alignment: .bottom) {
            Divider().background(Color.cardBorder)
        }
        .contentShape(Rectangle())
        .gesture(minimizeDrag)
    }

    private var progressBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Color.inputBackground.frame(height: 4)
                Color.gymOrange
                    .frame(width: geo.size.width * state.progress, height: 4)
                    .animation(.easeInOut(duration: 0.3), value: state.progress)
            }
        }
        .frame(height: 4)
    }

    // MARK: - Helpers

    private func ghostButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.inputBorder, style: StrokeStyle(lineWidth: 1, dash: [6]))
                )
        }
    }

    private func finishWorkout() {
        onFinish()
    }
}

// MARK: - Exercise Card

private struct ExerciseCard: View {
    @Binding var exercise: ActiveExercise
    let unit: String
    let onCompleteSet:   (Int, Int) -> Void   // (variantIndex, setIndex)
    let onUncompleteSet: (Int, Int) -> Void   // (variantIndex, setIndex)
    let onAddSet:        (Int) -> Void        // (variantIndex)
    let onDeleteSet:     (Int, Int) -> Void   // (variantIndex, setIndex)
    let onRestChange:    (Int) -> Void        // new rest seconds
    let onAddAlternate:  () -> Void

    @State private var showSwapSheet = false
    @State private var showRestEditor = false

    private var hasAlternatives: Bool { exercise.variants.count > 1 }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().background(Color.cardBorder)

            TabView(selection: $exercise.currentVariantIndex) {
                ForEach(exercise.variants.indices, id: \.self) { vi in
                    variantBody(variantIndex: vi)
                        .tag(vi)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: cardHeight)
        }
        .cardStyle(highlighted: exercise.allDone)
        .confirmationDialog(
            "Swap exercise",
            isPresented: $showSwapSheet,
            titleVisibility: .visible
        ) {
            ForEach(exercise.variants.indices, id: \.self) { i in
                Button(exercise.variants[i].exerciseName) {
                    withAnimation { exercise.currentVariantIndex = i }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var header: some View {
        let variant = exercise.current
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(variant.exerciseName)
                    .fontWeight(.bold)
                    .foregroundStyle(Color.textPrimary)
                HStack(spacing: 4) {
                    Text(ExerciseData.info(for: variant.exerciseId)?.category ?? "")
                    Text("·")
                    Button { showRestEditor = true } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "timer")
                            Text("Rest \(exercise.restSeconds)s")
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .bold))
                        }
                        .foregroundStyle(Color.gymOrange)
                    }
                    .popover(isPresented: $showRestEditor) {
                        RestStepper(seconds: exercise.restSeconds, onChange: onRestChange)
                            .presentationCompactAdaptation(.popover)
                    }
                }
                .font(.caption)
                .foregroundStyle(Color.textSecondary)
            }
            Spacer()
            if hasAlternatives {
                pageDots
                Button { showSwapSheet = true } label: {
                    Image(systemName: "rectangle.stack")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.gymOrange)
                        .padding(7)
                        .background(Color.inputBackground)
                        .clipShape(Circle())
                }
                .accessibilityLabel("Swap exercise")
            }
            Button(action: onAddAlternate) {
                Image(systemName: "plus.rectangle.on.rectangle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.gymOrange)
                    .padding(7)
                    .background(Color.inputBackground)
                    .clipShape(Circle())
            }
            .accessibilityLabel("Add alternate exercise")
            if exercise.allDone {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.completedGreen)
                    .font(.title3)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(exercise.allDone ? Color.completedBg : Color.cardBackground)
    }

    private var pageDots: some View {
        HStack(spacing: 4) {
            ForEach(exercise.variants.indices, id: \.self) { i in
                Circle()
                    .fill(i == exercise.currentVariantIndex ? Color.gymOrange : Color.textMuted.opacity(0.35))
                    .frame(width: 6, height: 6)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: exercise.currentVariantIndex)
    }

    private func variantBody(variantIndex: Int) -> some View {
        VStack(spacing: 0) {
            // Set column headers
            HStack(spacing: 6) {
                Text("SET").frame(width: 28)
                Text("PREV").frame(maxWidth: .infinity)
                Text(unit.uppercased()).frame(maxWidth: .infinity)
                Text("REPS").frame(maxWidth: .infinity)
                Spacer().frame(width: 24)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color.textMuted)
            .padding(.horizontal, 14)
            .padding(.top, 8)

            VStack(spacing: 6) {
                ForEach(exercise.variants[variantIndex].sets.indices, id: \.self) { j in
                    SetRow(
                        set:         $exercise.variants[variantIndex].sets[j],
                        setNumber:   j + 1,
                        canDelete:   exercise.variants[variantIndex].sets.count > 1,
                        onComplete:  { onCompleteSet(variantIndex, j) },
                        onUncomplete: { onUncompleteSet(variantIndex, j) },
                        onDelete:    { onDeleteSet(variantIndex, j) }
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)

            Button { onAddSet(variantIndex) } label: {
                Text("+ Add Set")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.textMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.rowBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.inputBorder, style: StrokeStyle(lineWidth: 1, dash: [5]))
                    )
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)

            notesField(variantIndex: variantIndex)
                .padding(.horizontal, 14)
                .padding(.bottom, 12)

            Spacer(minLength: 0)
        }
    }

    private func notesField(variantIndex: Int) -> some View {
        ZStack(alignment: .topLeading) {
            if exercise.variants[variantIndex].notes.isEmpty {
                Text("Notes — machine settings, cues…")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.textMuted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 9)
            }
            TextEditor(text: $exercise.variants[variantIndex].notes)
                .font(.system(size: 13))
                .foregroundStyle(Color.textSecondary)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 36, maxHeight: 80)
        }
        .background(Color.rowBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.cardBorder, lineWidth: 1))
    }

    private var cardHeight: CGFloat {
        let maxSets = exercise.variants.map { $0.sets.count }.max() ?? 1
        let setRowHeight: CGFloat = 42
        let chrome: CGFloat = 32 /* col header */ + 12 + 40 /* add set */ + 100 /* notes */ + 24 /* paddings */
        return chrome + CGFloat(maxSets) * setRowHeight
    }
}

// MARK: - Set Row

private struct SetRow: View {
    @Binding var set: ActiveSet
    let setNumber: Int
    let canDelete: Bool
    let onComplete:   () -> Void
    let onUncomplete: () -> Void
    let onDelete:     () -> Void

    @State private var weightText = ""
    @State private var repsText   = ""

    var body: some View {
        HStack(spacing: 6) {
            // Completion circle — tap to complete; tap again to undo
            Button(action: { set.isDone ? onUncomplete() : onComplete() }) {
                ZStack {
                    Circle()
                        .strokeBorder(set.isDone ? Color.completedGreen : Color.inputBorder, lineWidth: 2)
                        .background(Circle().fill(set.isDone ? Color.completedGreen : Color.clear))
                    if set.isDone {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                    } else {
                        Text("\(setNumber)")
                            .font(.caption.bold())
                            .foregroundStyle(Color.gymOrange)
                    }
                }
            }
            .frame(width: 28, height: 28)

            // Previous workout stats
            Group {
                if let pw = set.previousWeight, let pr = set.previousReps {
                    Text("\(String(format: "%g", pw))×\(pr)")
                } else {
                    Text("—")
                }
            }
            .frame(maxWidth: .infinity)
            .font(.caption)
            .foregroundStyle(Color.textMuted)

            // Weight
            TextField("0", text: $weightText)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(set.isDone ? Color.completedInput : Color.inputBackground)
                .foregroundStyle(set.isDone ? Color.completedGreen : Color.textPrimary)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.inputBorder, lineWidth: 1))
                .onChange(of: weightText) { _, newVal in
                    if let v = Double(newVal) { set.weight = v }
                }

            // Reps
            TextField("0", text: $repsText)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(set.isDone ? Color.completedInput : Color.inputBackground)
                .foregroundStyle(set.isDone ? Color.completedGreen : Color.textPrimary)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.inputBorder, lineWidth: 1))
                .onChange(of: repsText) { _, newVal in
                    if let v = Int(newVal) { set.reps = v }
                }

            // Delete
            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.destructiveRed)
            }
            .frame(width: 24)
            .opacity(canDelete ? 1 : 0.25)
            .disabled(!canDelete)
        }
        .onAppear {
            weightText = set.weight == 0 ? "" : String(format: "%g", set.weight)
            repsText   = set.reps == 0   ? "" : "\(set.reps)"
        }
    }
}

// MARK: - Rest Stepper

private struct RestStepper: View {
    let seconds: Int
    let onChange: (Int) -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text("Rest Time")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.textPrimary)

            Text(Fmt.duration(seconds))
                .font(.system(size: 34, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.gymOrange)

            HStack(spacing: 12) {
                stepButton(label: "−15s") { onChange(seconds - 15) }
                    .disabled(seconds <= 15)
                stepButton(label: "+15s") { onChange(seconds + 15) }
                    .disabled(seconds >= 600)
            }
        }
        .padding(20)
        .frame(width: 240)
    }

    private func stepButton(label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Color.inputBackground)
                .foregroundStyle(Color.textPrimary)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }
}
