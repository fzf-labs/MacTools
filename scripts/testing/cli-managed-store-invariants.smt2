; Run with /opt/homebrew/bin/z3 scripts/testing/cli-managed-store-invariants.smt2.
; Models CLIManagedStore crash recovery (pending updates with recoveryPrevious)
; and version deletion protection across active / previous / recoveryPrevious.
(set-option :produce-models true)

; Distinct version IDs (> 0 means present, 0 means nil).
(declare-const active Int)
(declare-const previous Int)
(declare-const recoveryPrevious Int)
(declare-const rollbackCandidate Int)
(declare-const pending Bool)

; Initial state prior to commit: three distinct versions (e.g. v3 pending over v2 with prior v1).
(assert (> rollbackCandidate 0))
(assert (= previous rollbackCandidate))
(assert (> recoveryPrevious 0))
(assert (distinct active previous recoveryPrevious))
(assert pending)

; Old recovery without recoveryPrevious cleared previous to 0 upon crash recovery.
(define-fun oldRecoveredPrevious () Int 0)
; Fixed recovery shifts pending: active <- previous, previous <- recoveryPrevious, recoveryPrevious <- 0.
(define-fun fixedRecoveredActive () Int previous)
(define-fun fixedRecoveredPrevious () Int recoveryPrevious)

(echo "Without recoveryPrevious, crash recovery loses rollback target (sat)")
(push)
(assert (= oldRecoveredPrevious 0))
(check-sat)
(get-value (active previous oldRecoveredPrevious))
(pop)

; Version deletion guard before vs during recovery.
(declare-const deleteTarget Int)
(assert (> deleteTarget 0))
(define-fun referencedBeforeRecovery () Bool
  (or (= deleteTarget active) (= deleteTarget previous) (= deleteTarget recoveryPrevious)))
(define-fun referencedAfterRecovery () Bool
  (or (= deleteTarget fixedRecoveredActive) (= deleteTarget fixedRecoveredPrevious)))

(define-fun canDeleteOldGuard () Bool
  (and (not (= deleteTarget active)) (not (= deleteTarget previous))))
(define-fun canDeleteFixedGuard () Bool
  (not referencedBeforeRecovery))

(echo "Without recoveryPrevious in requireUnreferencedVersion, crash-reachable rollback could be deleted (sat)")
(push)
(assert canDeleteOldGuard)
(assert (= deleteTarget recoveryPrevious))
(check-sat)
(get-value (active previous recoveryPrevious deleteTarget))
(pop)

(echo "Fixed guard forbids deleting any version reachable before or after crash recovery (unsat)")
(push)
(assert canDeleteFixedGuard)
(assert referencedAfterRecovery)
(check-sat)
(pop)
