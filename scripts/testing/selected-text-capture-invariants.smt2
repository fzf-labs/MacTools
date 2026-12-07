; Run with z3 scripts/testing/selected-text-capture-invariants.smt2.
; Clipboard versions are observations of the pasteboard, not writer identities.
(set-option :produce-models true)

(declare-const cancelled Bool)
(declare-const returnedText Bool)
(declare-const fallbackExists Bool)
(define-fun oldPublishes () Bool returnedText)
(define-fun publishes () Bool (and returnedText (not cancelled)))
(define-fun triesFallback () Bool (and (not returnedText) fallbackExists (not cancelled)))

(echo "A strategy that ignores cancellation could publish a late result (sat)")
(push)
(assert (and cancelled oldPublishes))
(check-sat)
(get-value (cancelled returnedText))
(pop)

(echo "After a cancelled strategy neither its text nor a fallback can be used (unsat)")
(push)
(assert (and cancelled (or publishes triesFallback)))
(check-sat)
(pop)

(declare-const beforeModifiers Int)
(declare-const beforeCopyEvent Int)
(declare-const observedVersion Int)
(assert (and (>= beforeModifiers 0) (<= beforeModifiers beforeCopyEvent) (<= beforeCopyEvent observedVersion)))

(echo "The old baseline attributed a write during modifier release to the copy event (sat)")
(push)
(assert (= beforeCopyEvent observedVersion))
(assert (distinct observedVersion beforeModifiers))
(check-sat)
(get-value (beforeModifiers beforeCopyEvent observedVersion))
(pop)

(echo "A clipboard write before posting cannot satisfy the new baseline when no write follows (unsat)")
(push)
(assert (= beforeCopyEvent observedVersion))
(assert (distinct observedVersion beforeCopyEvent))
(check-sat)
(pop)

(declare-const capturedPID Int)
(declare-const currentPID Int)
(declare-const releasedModifiers Bool)
(assert (and (> capturedPID 0) (> currentPID 0)))

(echo "The old globally posted copy could reach a newly focused application (sat)")
(push)
(assert (distinct currentPID capturedPID))
(check-sat)
(get-value (capturedPID currentPID))
(pop)

(echo "An admitted copy uses the captured PID and requires the modifiers to be clear (unsat)")
(push)
(declare-const postedTo Int)
(assert (and releasedModifiers (= postedTo capturedPID)))
(assert (or (not releasedModifiers) (distinct postedTo capturedPID)))
(check-sat)
(pop)

(declare-const versionAtRestoreGuard Int)
(declare-const versionAtWrite Int)
(assert (<= observedVersion versionAtRestoreGuard versionAtWrite))
(define-fun canRestore () Bool (and (not cancelled) (= observedVersion versionAtRestoreGuard)))

(echo "Restoration cannot overwrite a newer version detected at its final guard (unsat)")
(push)
(assert (and canRestore (> versionAtRestoreGuard observedVersion)))
(check-sat)
(pop)

(echo "A write between the final version check and the native restore remains possible (sat)")
(push)
(assert (and canRestore (> versionAtWrite versionAtRestoreGuard)))
(check-sat)
(get-value (observedVersion versionAtRestoreGuard versionAtWrite))
(pop)

; Model each main actor finish call after continuation registration.
; Worker, timeout, and cancellation all use the same transition.
(declare-datatypes () ((Completion (state (pending Bool) (resumes Int)))))
(define-fun finish ((s Completion)) Completion
  (ite (pending s) (state false (+ (resumes s) 1)) s))
(define-fun validCompletion ((s Completion)) Bool
  (= (resumes s) (ite (pending s) 0 1)))
(declare-const completion Completion)

(echo "Every completion transition preserves at most one resume (unsat)")
(push)
(assert (and (validCompletion completion) (not (validCompletion (finish completion)))))
(check-sat)
(pop)

; The turn is either still queued when the actor handles cancellation,
; or it has already been granted and the cancelled owner must release it.
(declare-datatypes () ((Turn queued granted released)))
(define-fun handoff ((turn Turn)) Turn (ite (= turn queued) granted turn))
(define-fun cancelWaiter ((turn Turn)) Turn (ite (= turn queued) released turn))
(define-fun exitCancelledHolder ((turn Turn)) Turn (ite (= turn granted) released turn))
(declare-const handoffFirst Bool)
(define-fun atCancellation () Turn (ite handoffFirst (handoff queued) queued))
(define-fun oldRecordsCancellationMarker () Bool (distinct atCancellation queued))
(define-fun afterBoth () Turn
  (ite handoffFirst (cancelWaiter (handoff queued)) (handoff (cancelWaiter queued))))

(echo "An old gate could retain a cancellation marker after granting the turn (sat)")
(push)
(assert (and (= afterBoth granted) oldRecordsCancellationMarker))
(check-sat)
(get-value (handoffFirst atCancellation oldRecordsCancellationMarker))
(pop)

(echo "A cancelled wait resolves without retaining a turn in either event order (unsat)")
(push)
(assert (distinct released (exitCancelledHolder afterBoth)))
(check-sat)
(pop)
