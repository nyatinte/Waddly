/-
Formal model of `PetImageStorage.stage`'s frame-write phase (`Sources/WaddlyCore/PetImageStorage.swift`).
Proves that the concurrent worker loop with the index-ordered skip rule matches the original
sequential `stage` (`origin/main` 214bf44) across all pending frame lists and valid schedules,
and exhibits a concrete counterexample for the earlier `firstError != nil` skip rule (`091e4c3`).
-/

namespace WaddlyFormal

/-- Outcome of `PetImageStorage.writePendingFrame(_:)` (`Sources/WaddlyCore/PetImageStorage.swift`). -/
inductive WriteOutcome (E : Type) where
  | ok
  | err (e : E)
  deriving DecidableEq, Repr

/-- Mirrors `PendingStageFrame` (`Sources/WaddlyCore/PetImageStorage.swift`). -/
structure PendingStageFrame (F E : Type) where
  url : F
  outcome : WriteOutcome E
  deriving DecidableEq, Repr

/-- Observable result of `PetImageStorage.stage` (`Sources/WaddlyCore/PetImageStorage.swift`). -/
structure StageResult (F E M : Type) where
  diskFiles : List F
  outcome : Except E M
  deriving Repr

/-- Mirrors `StageWriteState` (`Sources/WaddlyCore/PetImageStorage.swift`). -/
structure StageWriteState (F E : Type) where
  created : List F := []
  firstError : Option (Nat × E) := none
  deriving DecidableEq, Repr

/-- Mirrors `StageWriteState.recordError(_:at:)` (`Sources/WaddlyCore/PetImageStorage.swift`). -/
def StageWriteState.recordError (s : StageWriteState F E) (e : E) (index : Nat) :
    StageWriteState F E :=
  match s.firstError with
  | some (existingIdx, _) =>
    if existingIdx < index then s else { s with firstError := some (index, e) }
  | none => { s with firstError := some (index, e) }

/-- Mirrors the fixed `StageWriteState.shouldSkip(index:)` (`Sources/WaddlyCore/PetImageStorage.swift`). -/
def StageWriteState.shouldSkip (s : StageWriteState F E) (index : Nat) : Bool :=
  match s.firstError with
  | some (existingIdx, _) => existingIdx < index
  | none => false

/-- Mirrors the broken `firstError != nil` skip guard from `091e4c3`. -/
def StageWriteState.shouldSkipBroken (s : StageWriteState F E) (_index : Nat) : Bool :=
  s.firstError.isSome

/--
Mirrors sequential `PetImageStorage.stage` at `origin/main` (`214bf44`):
writes pending frames in order, stopping at the first failure and rolling back all created files.
-/
def stageSequential [DecidableEq F] (pending : List (PendingStageFrame F E)) (mapping : M) :
    StageResult F E M :=
  let rec go (rest : List (PendingStageFrame F E)) (disk created : List F) : StageResult F E M :=
    match rest with
    | [] => { diskFiles := disk, outcome := .ok mapping }
    | item :: more =>
      match item.outcome with
      | .ok => go more (item.url :: disk) (item.url :: created)
      | .err e =>
        { diskFiles := disk.filter (fun f => !created.contains f)
          outcome := .error e }
  go pending [] []

/-- One atomic lock-step event in `DispatchQueue.concurrentPerform`. -/
inductive Step where
  | start (index : Nat)
  | finish (index : Nat)
  deriving DecidableEq, Repr

def Step.index : Step → Nat
  | .start i => i
  | .finish i => i

/-- Combined filesystem and synchronized `StageWriteState` during `writePendingFrames`. -/
structure ExecState (F E : Type) where
  disk : List F := []
  state : StageWriteState F E := {}
  inFlight : List Nat := []
  deriving DecidableEq, Repr

/--
Single step of `PetImageStorage.writePendingFrames` (`Sources/WaddlyCore/PetImageStorage.swift`):
`start i` checks the skip guard under lock; `finish i` executes `writePendingFrame(pending[i])`
and updates `created` or `firstError` under lock if `i` was not skipped.
-/
def stepConcurrent (skipRule : StageWriteState F E → Nat → Bool)
    (pending : List (PendingStageFrame F E)) (exec : ExecState F E) : Step → ExecState F E
  | .start i =>
    if skipRule exec.state i then exec
    else { exec with inFlight := i :: exec.inFlight }
  | .finish i =>
    if i ∈ exec.inFlight then
      let remaining := exec.inFlight.filter (· != i)
      match pending[i]? with
      | none => { exec with inFlight := remaining }
      | some item =>
        match item.outcome with
        | .ok =>
          { disk := item.url :: exec.disk
            state := { exec.state with created := item.url :: exec.state.created }
            inFlight := remaining }
        | .err e =>
          { exec with
            state := exec.state.recordError e i
            inFlight := remaining }
    else exec

def runConcurrent (skipRule : StageWriteState F E → Nat → Bool)
    (pending : List (PendingStageFrame F E)) (steps : List Step) : ExecState F E :=
  steps.foldl (stepConcurrent skipRule pending) {}

/-- Mirrors `PetImageStorage.writePendingFrames` (`Sources/WaddlyCore/PetImageStorage.swift`). -/
def stageConcurrentWith [DecidableEq F] (skipRule : StageWriteState F E → Nat → Bool)
    (pending : List (PendingStageFrame F E)) (mapping : M) (steps : List Step) :
    StageResult F E M :=
  match pending with
  | [] => { diskFiles := [], outcome := .ok mapping }
  | [item] =>
    match item.outcome with
    | .ok => { diskFiles := [item.url], outcome := .ok mapping }
    | .err e => { diskFiles := [], outcome := .error e }
  | _ =>
    let final := runConcurrent skipRule pending steps
    match final.state.firstError with
    | some (_, e) =>
      { diskFiles := final.disk.filter (fun f => !final.state.created.contains f)
        outcome := .error e }
    | none =>
      { diskFiles := final.disk
        outcome := .ok mapping }

/-- Concurrent `stage` using the fixed `StageWriteState.shouldSkip(index:)` rule. -/
def stageConcurrent [DecidableEq F] (pending : List (PendingStageFrame F E)) (mapping : M)
    (steps : List Step) : StageResult F E M :=
  stageConcurrentWith StageWriteState.shouldSkip pending mapping steps

/-- Concurrent `stage` using the broken `firstError != nil` skip rule from `091e4c3`. -/
def stageConcurrentBroken [DecidableEq F] (pending : List (PendingStageFrame F E)) (mapping : M)
    (steps : List Step) : StageResult F E M :=
  stageConcurrentWith StageWriteState.shouldSkipBroken pending mapping steps

/--
Every valid concurrent schedule for `n` iterations has each index `i < n` start once and
finish once in `start i ... finish i` order, with no out-of-range indices.
-/
def ValidSchedule (n : Nat) (steps : List Step) : Prop :=
  (∀ s ∈ steps, s.index < n) ∧
  ∀ i, i < n →
    ∃ pre mid post,
      steps = pre ++ [Step.start i] ++ mid ++ [Step.finish i] ++ post ∧
      (∀ s ∈ pre, s.index ≠ i) ∧
      (∀ s ∈ mid, s.index ≠ i) ∧
      (∀ s ∈ post, s.index ≠ i)

/-! ## Concrete counterexample showing `091e4c3`'s skip rule violates sequential equivalence -/

private def counterexamplePending : List (PendingStageFrame Nat Nat) :=
  [⟨0, .err 10⟩, ⟨1, .err 20⟩]

private def counterexampleSteps : List Step :=
  [.start 1, .finish 1, .start 0, .finish 0]

theorem broken_skip_rule_counterexample :
    ValidSchedule counterexamplePending.length counterexampleSteps ∧
    (stageConcurrentBroken counterexamplePending () counterexampleSteps).outcome ≠
      (stageSequential counterexamplePending ()).outcome := by
  refine ⟨⟨?_, ?_⟩, ?_⟩
  · intro s hs
    simp [counterexampleSteps] at hs
    rcases hs with rfl | rfl | rfl | rfl <;> decide
  · intro i hi
    simp [counterexamplePending] at hi
    have hi2 : i = 0 ∨ i = 1 := by omega
    rcases hi2 with rfl | rfl
    · refine ⟨[.start 1, .finish 1], [], [], rfl, ?_, ?_, ?_⟩ <;> simp [Step.index]
    · refine ⟨[], [], [.start 0, .finish 0], rfl, ?_, ?_, ?_⟩ <;> simp [Step.index]
  · simp [stageConcurrentBroken, stageConcurrentWith, runConcurrent, stepConcurrent,
      StageWriteState.shouldSkipBroken, StageWriteState.recordError,
      stageSequential, stageSequential.go, counterexamplePending, counterexampleSteps]

/-! ## Sequential characterization -/

private def firstFailureGo (idx : Nat) : List (PendingStageFrame F E) → Option (Nat × E)
  | [] => none
  | item :: rest =>
    match item.outcome with
    | .ok => firstFailureGo (idx + 1) rest
    | .err e => some (idx, e)

private def firstFailure? (pending : List (PendingStageFrame F E)) : Option (Nat × E) :=
  firstFailureGo 0 pending

private theorem filter_not_contains_self [DecidableEq F] (l : List F) :
    l.filter (fun f => !l.contains f) = [] := by
  rw [List.filter_eq_nil_iff]
  intro f hf
  simp [hf]

private theorem stageSequential_go_none [DecidableEq F]
    (rest : List (PendingStageFrame F E)) (idx : Nat) (disk : List F) (mapping : M)
    (h : firstFailureGo idx rest = none) :
    stageSequential.go mapping rest disk disk =
      { diskFiles := rest.foldl (fun acc item => item.url :: acc) disk, outcome := .ok mapping } := by
  induction rest generalizing idx disk with
  | nil => simp [stageSequential.go]
  | cons item more ih =>
    cases ho : item.outcome with
    | ok =>
      simp [firstFailureGo, ho] at h
      simp [stageSequential.go, ho, ih (idx + 1) (item.url :: disk) h]
    | err e =>
      simp [firstFailureGo, ho] at h

private theorem stageSequential_go_some [DecidableEq F]
    (rest : List (PendingStageFrame F E)) (idx k : Nat) (e : E) (disk : List F) (mapping : M)
    (h : firstFailureGo idx rest = some (k, e)) :
    stageSequential.go mapping rest disk disk = { diskFiles := [], outcome := .error e } := by
  induction rest generalizing idx disk with
  | nil => simp [firstFailureGo] at h
  | cons item more ih =>
    cases ho : item.outcome with
    | ok =>
      simp [firstFailureGo, ho] at h
      simp [stageSequential.go, ho, ih (idx + 1) (item.url :: disk) h]
    | err e' =>
      simp [firstFailureGo, ho] at h
      rcases h with ⟨_, rfl⟩
      simp [stageSequential.go, ho]

private theorem mem_foldl_cons_url (rest : List (PendingStageFrame F E)) (disk : List F) (f : F) :
    f ∈ rest.foldl (fun acc item => item.url :: acc) disk ↔
      f ∈ disk ∨ ∃ item ∈ rest, item.url = f := by
  induction rest generalizing disk with
  | nil => simp
  | cons item more ih =>
    simp only [List.foldl_cons]
    rw [ih (item.url :: disk)]
    simp only [List.mem_cons]
    constructor
    · rintro ((rfl | hd) | ⟨x, hx, rfl⟩)
      · exact Or.inr ⟨item, Or.inl rfl, rfl⟩
      · exact Or.inl hd
      · exact Or.inr ⟨x, Or.inr hx, rfl⟩
    · rintro (hd | ⟨x, rfl | hm, rfl⟩)
      · exact Or.inl (Or.inr hd)
      · exact Or.inl (Or.inl rfl)
      · exact Or.inr ⟨x, hm, rfl⟩

private theorem firstFailureGo_none_mem (rest : List (PendingStageFrame F E)) (idx : Nat)
    (h : firstFailureGo idx rest = none) :
    ∀ item ∈ rest, item.outcome = .ok := by
  induction rest generalizing idx with
  | nil => intro _ hmem; cases hmem
  | cons item more ih =>
    intro x hx
    cases ho : item.outcome with
    | ok =>
      simp [firstFailureGo, ho] at h
      rcases List.mem_cons.mp hx with rfl | hm
      · exact ho
      · exact ih (idx + 1) h x hm
    | err e =>
      simp [firstFailureGo, ho] at h

private theorem firstFailureGo_some_spec (rest : List (PendingStageFrame F E)) (idx k : Nat) (e : E)
    (h : firstFailureGo idx rest = some (k, e)) :
    idx ≤ k ∧
    (∃ item, rest[k - idx]? = some item ∧ item.outcome = .err e) ∧
    (∀ j < k - idx, ∀ item, rest[j]? = some item → item.outcome = .ok) := by
  induction rest generalizing idx with
  | nil => simp [firstFailureGo] at h
  | cons item more ih =>
    cases ho : item.outcome with
    | ok =>
      simp [firstFailureGo, ho] at h
      obtain ⟨hle, ⟨w, hw, hwo⟩, hmin⟩ := ih (idx + 1) h
      have hsub : k - idx = (k - (idx + 1)) + 1 := by omega
      refine ⟨by omega, ⟨w, ?_, hwo⟩, ?_⟩
      · rw [hsub]; simpa using hw
      · intro j hj y hy
        cases j with
        | zero =>
          simp at hy
          subst hy
          exact ho
        | succ j' =>
          simp at hy
          exact hmin j' (by omega) y hy
    | err e' =>
      simp [firstFailureGo, ho] at h
      rcases h with ⟨rfl, rfl⟩
      refine ⟨Nat.le_refl _, ⟨item, by simp, ho⟩, ?_⟩
      intro j hj
      omega

private theorem firstFailure_none_mem (pending : List (PendingStageFrame F E))
    (h : firstFailure? pending = none) :
    ∀ item ∈ pending, item.outcome = .ok :=
  firstFailureGo_none_mem pending 0 h

private theorem firstFailure_some_spec (pending : List (PendingStageFrame F E)) (k : Nat) (e : E)
    (h : firstFailure? pending = some (k, e)) :
    k < pending.length ∧
    (∃ item, pending[k]? = some item ∧ item.outcome = .err e) ∧
    (∀ j < k, ∀ item, pending[j]? = some item → item.outcome = .ok) := by
  obtain ⟨_, ⟨item, hi, hio⟩, hmin⟩ := firstFailureGo_some_spec pending 0 k e h
  simp only [Nat.sub_zero] at hi hmin
  obtain ⟨hk, _⟩ := List.getElem?_eq_some_iff.mp hi
  exact ⟨hk, ⟨item, hi, hio⟩, hmin⟩

/-! ## Concurrent execution invariants -/

private def Inv (pending : List (PendingStageFrame F E)) (exec : ExecState F E) : Prop :=
  exec.disk = exec.state.created ∧
  (∀ f ∈ exec.disk, ∃ item ∈ pending, item.url = f) ∧
  match exec.state.firstError with
  | none => True
  | some (idx, e) => ∃ item, pending[idx]? = some item ∧ item.outcome = .err e

private theorem inv_init (pending : List (PendingStageFrame F E)) : Inv pending {} := by
  refine ⟨rfl, ?_, trivial⟩
  intro _ hf
  cases hf

private theorem stepConcurrent_preserves_inv (skipRule : StageWriteState F E → Nat → Bool)
    (pending : List (PendingStageFrame F E)) (exec : ExecState F E) (s : Step)
    (h : Inv pending exec) :
    Inv pending (stepConcurrent skipRule pending exec s) := by
  rcases h with ⟨hdisk, hmem, herr⟩
  cases s with
  | start i =>
    simp only [stepConcurrent]
    split
    · exact ⟨hdisk, hmem, herr⟩
    · exact ⟨hdisk, hmem, herr⟩
  | finish i =>
    simp only [stepConcurrent]
    split
    · cases hget : pending[i]? with
      | none => exact ⟨hdisk, hmem, herr⟩
      | some item =>
        cases ho : item.outcome with
        | ok =>
          simp only [ho]
          refine ⟨by simp [hdisk], ?_, herr⟩
          intro f hf
          rcases List.mem_cons.mp hf with rfl | hf'
          · exact ⟨item, List.mem_of_getElem? hget, rfl⟩
          · exact hmem f hf'
        | err e =>
          simp only [ho, StageWriteState.recordError]
          cases hfe : exec.state.firstError with
          | none => exact ⟨hdisk, hmem, ⟨item, hget, ho⟩⟩
          | some p =>
            rcases p with ⟨idx, e'⟩
            simp only
            split
            · refine ⟨hdisk, hmem, ?_⟩
              simp only [hfe]
              rw [hfe] at herr
              exact herr
            · exact ⟨hdisk, hmem, ⟨item, hget, ho⟩⟩
    · exact ⟨hdisk, hmem, herr⟩

private theorem foldl_preserves_inv (skipRule : StageWriteState F E → Nat → Bool)
    (pending : List (PendingStageFrame F E)) (steps : List Step) (exec : ExecState F E)
    (h : Inv pending exec) :
    Inv pending (steps.foldl (stepConcurrent skipRule pending) exec) := by
  induction steps generalizing exec with
  | nil => exact h
  | cons s rest ih =>
    exact ih (stepConcurrent skipRule pending exec s) (stepConcurrent_preserves_inv skipRule pending exec s h)

private theorem stepConcurrent_disk_mono (skipRule : StageWriteState F E → Nat → Bool)
    (pending : List (PendingStageFrame F E)) (exec : ExecState F E) (s : Step) (f : F)
    (hf : f ∈ exec.disk) :
    f ∈ (stepConcurrent skipRule pending exec s).disk := by
  cases s with
  | start i =>
    simp only [stepConcurrent]
    split <;> exact hf
  | finish i =>
    simp only [stepConcurrent]
    split
    · cases hget : pending[i]? with
      | none => exact hf
      | some item =>
        cases ho : item.outcome with
        | ok => simp only [ho]; exact List.mem_cons_of_mem _ hf
        | err _ => simp only [ho]; exact hf
    · exact hf

private theorem foldl_disk_mono (skipRule : StageWriteState F E → Nat → Bool)
    (pending : List (PendingStageFrame F E)) (steps : List Step) (exec : ExecState F E) (f : F)
    (hf : f ∈ exec.disk) :
    f ∈ (steps.foldl (stepConcurrent skipRule pending) exec).disk := by
  induction steps generalizing exec with
  | nil => exact hf
  | cons s rest ih =>
    exact ih _ (stepConcurrent_disk_mono skipRule pending exec s f hf)

private theorem stepConcurrent_inFlight_of_ne (skipRule : StageWriteState F E → Nat → Bool)
    (pending : List (PendingStageFrame F E)) (exec : ExecState F E) (s : Step) (i : Nat)
    (hne : s.index ≠ i) (hin : i ∈ exec.inFlight) :
    i ∈ (stepConcurrent skipRule pending exec s).inFlight := by
  cases s with
  | start j =>
    simp only [Step.index] at hne
    simp only [stepConcurrent]
    split
    · exact hin
    · exact List.mem_cons_of_mem _ hin
  | finish j =>
    simp only [Step.index] at hne
    simp only [stepConcurrent]
    split
    · have hneq : (i != j) = true := bne_iff_ne.mpr (Ne.symm hne)
      cases hget : pending[j]? with
      | none =>
        simp [hin, hneq]
      | some item =>
        cases ho : item.outcome <;> simp [ho, hin, hneq]
    · exact hin

private theorem foldl_inFlight_of_ne (skipRule : StageWriteState F E → Nat → Bool)
    (pending : List (PendingStageFrame F E)) (steps : List Step) (exec : ExecState F E) (i : Nat)
    (hsteps : ∀ s ∈ steps, s.index ≠ i) (hin : i ∈ exec.inFlight) :
    i ∈ (steps.foldl (stepConcurrent skipRule pending) exec).inFlight := by
  induction steps generalizing exec with
  | nil => exact hin
  | cons s rest ih =>
    apply ih
    · intro x hx; exact hsteps x (.tail _ hx)
    · exact stepConcurrent_inFlight_of_ne skipRule pending exec s i (hsteps s (.head _)) hin

private theorem stepConcurrent_finish_ok_disk (skipRule : StageWriteState F E → Nat → Bool)
    (pending : List (PendingStageFrame F E)) (exec : ExecState F E) (i : Nat)
    (item : PendingStageFrame F E) (hin : i ∈ exec.inFlight)
    (hget : pending[i]? = some item) (ho : item.outcome = .ok) :
    (stepConcurrent skipRule pending exec (.finish i)).disk = item.url :: exec.disk := by
  simp [stepConcurrent, hin, hget, ho]

private theorem stageConcurrent_all_ok [DecidableEq F]
    (pending : List (PendingStageFrame F E)) (mapping : M) (steps : List Step)
    (hsched : ValidSchedule pending.length steps)
    (hnone : firstFailure? pending = none) :
    let conc := stageConcurrent pending mapping steps
    conc.outcome = .ok mapping ∧
    ∀ f, f ∈ conc.diskFiles ↔ ∃ item ∈ pending, item.url = f := by
  have hok_mem := firstFailure_none_mem pending hnone
  cases hp : pending with
  | nil =>
    simp [stageConcurrent, stageConcurrentWith]
  | cons a rest =>
    cases hr : rest with
    | nil =>
      have ha : a.outcome = .ok := hok_mem a (by simp [hp])
      simp [stageConcurrent, stageConcurrentWith, ha]
      intro f
      constructor
      · intro hf; subst hf; exact rfl
      · intro hf; subst hf; exact rfl
    | cons b rest' =>
      subst hp hr
      let final := runConcurrent StageWriteState.shouldSkip (a :: b :: rest') steps
      have hinv : Inv (a :: b :: rest') final :=
        foldl_preserves_inv StageWriteState.shouldSkip (a :: b :: rest') steps {} (inv_init _)
      have hfe_none : final.state.firstError = none := by
        rcases hinv with ⟨_, _, herr⟩
        cases hfe : final.state.firstError with
        | none => rfl
        | some p =>
          rw [hfe] at herr
          rcases herr with ⟨item, hget, hio⟩
          have hok := hok_mem item (List.mem_of_getElem? hget)
          rw [hok] at hio
          cases hio
      have hconc_eq : stageConcurrent (a :: b :: rest') mapping steps =
          { diskFiles := final.disk, outcome := .ok mapping } := by
        simp [stageConcurrent, stageConcurrentWith, hfe_none, final]
      rw [hconc_eq]
      refine ⟨rfl, ?_⟩
      intro f
      constructor
      · exact hinv.2.1 f
      · rintro ⟨item, hitem, rfl⟩
        obtain ⟨i, hget⟩ := List.mem_iff_getElem?.mp hitem
        obtain ⟨hi, _⟩ := List.getElem?_eq_some_iff.mp hget
        obtain ⟨pre, mid, post, hsplit, _, hmid, _⟩ := hsched.2 i hi
        have hrun : final =
            post.foldl (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest'))
              (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest')
                (mid.foldl (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest'))
                  (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest')
                    (pre.foldl (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest')) {})
                    (.start i)))
                (.finish i)) := by
          simp only [final, runConcurrent, hsplit, List.foldl_append, List.foldl_cons, List.foldl_nil]
        rw [hrun]
        apply foldl_disk_mono
        let exec1 := pre.foldl (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest')) {}
        have hinv1 : Inv (a :: b :: rest') exec1 :=
          foldl_preserves_inv StageWriteState.shouldSkip (a :: b :: rest') pre {} (inv_init _)
        have hfe1 : exec1.state.firstError = none := by
          rcases hinv1 with ⟨_, _, herr1⟩
          cases hfe : exec1.state.firstError with
          | none => rfl
          | some p =>
            rw [hfe] at herr1
            rcases herr1 with ⟨w, hw, hwo⟩
            have hok := hok_mem w (List.mem_of_getElem? hw)
            rw [hok] at hwo
            cases hwo
        have hskip1 : exec1.state.shouldSkip i = false := by
          simp [StageWriteState.shouldSkip, hfe1]
        have hin2 : i ∈ (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest') exec1 (.start i)).inFlight := by
          simp [stepConcurrent, hskip1]
        have hin3 : i ∈ (mid.foldl (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest'))
            (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest') exec1 (.start i))).inFlight :=
          foldl_inFlight_of_ne _ (a :: b :: rest') mid _ i hmid hin2
        have ho_item : item.outcome = .ok := hok_mem item hitem
        have hgoal := stepConcurrent_finish_ok_disk StageWriteState.shouldSkip (a :: b :: rest')
          (mid.foldl (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest'))
            (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest') exec1 (.start i)))
          i item hin3 hget ho_item
        change item.url ∈
          (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest')
            (mid.foldl (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest'))
              (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest') exec1 (.start i)))
            (.finish i)).disk
        rw [hgoal]
        exact List.Mem.head _

private theorem stepConcurrent_preserves_min_err
    (pending : List (PendingStageFrame F E)) (k : Nat) (e₀ : E)
    (hmin : ∀ j < k, ∀ item, pending[j]? = some item → item.outcome = .ok)
    (exec : ExecState F E) (s : Step)
    (hs : s.index ≠ k)
    (_hinv : Inv pending exec)
    (hfe : exec.state.firstError = some (k, e₀)) :
    (stepConcurrent StageWriteState.shouldSkip pending exec s).state.firstError = some (k, e₀) := by
  cases s with
  | start j =>
    simp only [stepConcurrent]
    split <;> exact hfe
  | finish j =>
    simp only [Step.index] at hs
    simp only [stepConcurrent]
    split
    · cases hget : pending[j]? with
      | none => simp; exact hfe
      | some item =>
        cases ho : item.outcome with
        | ok => simp [ho]; exact hfe
        | err e' =>
          have hnotlt : ¬ j < k := by
            intro hlt
            have hok := hmin j hlt item hget
            rw [hok] at ho
            cases ho
          have hlt : k < j := by omega
          simp [ho, StageWriteState.recordError, hfe, hlt]
    · exact hfe

private theorem foldl_preserves_min_err
    (pending : List (PendingStageFrame F E)) (k : Nat) (e₀ : E)
    (hmin : ∀ j < k, ∀ item, pending[j]? = some item → item.outcome = .ok)
    (steps : List Step) (hsteps : ∀ s ∈ steps, s.index ≠ k)
    (exec : ExecState F E) (hinv : Inv pending exec)
    (hfe : exec.state.firstError = some (k, e₀)) :
    (steps.foldl (stepConcurrent StageWriteState.shouldSkip pending) exec).state.firstError =
      some (k, e₀) := by
  induction steps generalizing exec with
  | nil => exact hfe
  | cons s rest ih =>
    apply ih
    · intro x hx; exact hsteps x (.tail _ hx)
    · exact stepConcurrent_preserves_inv StageWriteState.shouldSkip pending exec s hinv
    · exact stepConcurrent_preserves_min_err pending k e₀ hmin exec s (hsteps s (.head _)) hinv hfe

private theorem stageConcurrent_some_err [DecidableEq F]
    (pending : List (PendingStageFrame F E)) (mapping : M) (steps : List Step)
    (hsched : ValidSchedule pending.length steps)
    (k : Nat) (e₀ : E) (hsome : firstFailure? pending = some (k, e₀)) :
    stageConcurrent pending mapping steps = { diskFiles := [], outcome := .error e₀ } := by
  obtain ⟨hk, ⟨item₀, hget₀, ho₀⟩, hmin⟩ := firstFailure_some_spec pending k e₀ hsome
  cases hp : pending with
  | nil => simp [hp] at hk
  | cons a rest =>
    cases hr : rest with
    | nil =>
      rw [hp, hr] at hsome
      cases hoa : a.outcome with
      | ok => simp [firstFailure?, firstFailureGo, hoa] at hsome
      | err ea =>
        simp [firstFailure?, firstFailureGo, hoa] at hsome
        rcases hsome with ⟨_, rfl⟩
        simp [stageConcurrent, stageConcurrentWith, hoa]
    | cons b rest' =>
      subst hp hr
      let final := runConcurrent StageWriteState.shouldSkip (a :: b :: rest') steps
      have hinv : Inv (a :: b :: rest') final :=
        foldl_preserves_inv StageWriteState.shouldSkip (a :: b :: rest') steps {} (inv_init _)
      obtain ⟨pre, mid, post, hsplit, _, hmid, hpost⟩ := hsched.2 k hk
      have hrun : final =
          post.foldl (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest'))
            (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest')
              (mid.foldl (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest'))
                (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest')
                  (pre.foldl (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest')) {})
                  (.start k)))
              (.finish k)) := by
        simp only [final, runConcurrent, hsplit, List.foldl_append, List.foldl_cons, List.foldl_nil]
      let exec3 :=
        mid.foldl (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest'))
          (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest')
            (pre.foldl (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest')) {})
            (.start k))
      let exec1 := pre.foldl (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest')) {}
      have hinv1 : Inv (a :: b :: rest') exec1 :=
        foldl_preserves_inv StageWriteState.shouldSkip (a :: b :: rest') pre {} (inv_init _)
      have hskip1 : exec1.state.shouldSkip k = false := by
        rcases hinv1 with ⟨_, _, herr1⟩
        cases hfe : exec1.state.firstError with
        | none => simp [StageWriteState.shouldSkip, hfe]
        | some p =>
          rcases p with ⟨idx, e1⟩
          rw [hfe] at herr1
          rcases herr1 with ⟨w, hw, hwo⟩
          have hnotlt : ¬ idx < k := by
            intro hlt
            have hok := hmin idx hlt w hw
            rw [hok] at hwo
            cases hwo
          simp [StageWriteState.shouldSkip, hfe, hnotlt]
      have hin2 : k ∈ (stepConcurrent StageWriteState.shouldSkip (a :: b :: rest') exec1 (.start k)).inFlight := by
        simp [stepConcurrent, hskip1]
      have hin3 : k ∈ exec3.inFlight :=
        foldl_inFlight_of_ne _ (a :: b :: rest') mid _ k hmid hin2
      have hinv3 : Inv (a :: b :: rest') exec3 :=
        foldl_preserves_inv StageWriteState.shouldSkip (a :: b :: rest') mid _
          (stepConcurrent_preserves_inv StageWriteState.shouldSkip (a :: b :: rest') exec1 (.start k) hinv1)
      let exec4 := stepConcurrent StageWriteState.shouldSkip (a :: b :: rest') exec3 (.finish k)
      have hinv4 : Inv (a :: b :: rest') exec4 :=
        stepConcurrent_preserves_inv StageWriteState.shouldSkip (a :: b :: rest') exec3 (.finish k) hinv3
      have hfe4 : exec4.state.firstError = some (k, e₀) := by
        have hstep4 : exec4 =
            { exec3 with
              state := exec3.state.recordError e₀ k
              inFlight := exec3.inFlight.filter (· != k) } := by
          simp [exec4, stepConcurrent, hin3, hget₀, ho₀]
        rw [hstep4]
        simp only [StageWriteState.recordError]
        rcases hinv3 with ⟨_, _, herr3⟩
        cases hfe3 : exec3.state.firstError with
        | none => rfl
        | some p =>
          rcases p with ⟨idx, e3⟩
          rw [hfe3] at herr3
          rcases herr3 with ⟨w, hw, hwo⟩
          have hnotlt : ¬ idx < k := by
            intro hlt
            have hok := hmin idx hlt w hw
            rw [hok] at hwo
            cases hwo
          simp [hnotlt]
      have hfe_final : final.state.firstError = some (k, e₀) := by
        rw [hrun]
        exact foldl_preserves_min_err (a :: b :: rest') k e₀ hmin post hpost exec4 hinv4 hfe4
      have hdisk_eq : final.disk = final.state.created := hinv.1
      simp [stageConcurrent, stageConcurrentWith, final, hfe_final, hdisk_eq]

/-! ## Main equivalence theorem -/

theorem stageConcurrent_matches_sequential [DecidableEq F]
    (pending : List (PendingStageFrame F E)) (mapping : M) (steps : List Step)
    (hsched : ValidSchedule pending.length steps) :
    let conc := stageConcurrent pending mapping steps
    let seq := stageSequential pending mapping
    conc.outcome = seq.outcome ∧
    (seq.outcome = .ok mapping → ∀ f, f ∈ conc.diskFiles ↔ f ∈ seq.diskFiles) ∧
    ((∃ e, seq.outcome = .error e) → conc.diskFiles = [] ∧ seq.diskFiles = []) := by
  cases hff : firstFailure? pending with
  | none =>
    have hseq : stageSequential pending mapping =
        { diskFiles := pending.foldl (fun acc item => item.url :: acc) []
          outcome := .ok mapping } :=
      stageSequential_go_none pending 0 [] mapping hff
    obtain ⟨hconc_out, hconc_mem⟩ := stageConcurrent_all_ok pending mapping steps hsched hff
    refine ⟨?_, ?_, ?_⟩
    · simp [hconc_out, hseq]
    · intro _ f
      rw [hconc_mem f, hseq]
      simp
    · intro ⟨e, he⟩
      simp [hseq] at he
  | some p =>
    rcases p with ⟨k, e₀⟩
    have hseq : stageSequential pending mapping = { diskFiles := [], outcome := .error e₀ } :=
      stageSequential_go_some pending 0 k e₀ [] mapping hff
    have hconc : stageConcurrent pending mapping steps =
        { diskFiles := [], outcome := .error e₀ } :=
      stageConcurrent_some_err pending mapping steps hsched k e₀ hff
    simp [hconc, hseq]

end WaddlyFormal
