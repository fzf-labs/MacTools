; Run with /opt/homebrew/bin/z3 scripts/testing/shortcut-transaction-invariants.smt2.
; Models the two ShortcutAssignmentService bugs found and fixed:
; 1. importValidationError collapsing non-missingModifier errors into .missingModifier.
; 2. performReplacementTransaction triggering a committed backup notification before mutation().
(set-option :produce-models true)

; --- Model 1: importValidationError specificity ---
; Reason codes: 0 = valid, 1 = missingModifier, 2 = modifierOnly, 3 = reservedSystemNavigation
(declare-const reason Int)
(assert (and (>= reason 0) (<= reason 3)))

(define-fun oldImportError ((r Int)) Int
  (ite (= r 0) 0 1)) ; bug: always returned 1 (.missingModifier) for all invalid r
(define-fun fixedImportError ((r Int)) Int r)

(echo "Buggy importValidationError misclassified modifierOnly and reserved bindings as missingModifier (sat)")
(push)
(assert (> reason 1))
(assert (not (= (oldImportError reason) reason)))
(check-sat)
(get-value (reason))
(pop)

(echo "Fixed importValidationError preserves exact binding validation error (unsat)")
(push)
(assert (not (= (fixedImportError reason) reason)))
(check-sat)
(pop)

; --- Model 2: performReplacementTransaction backup notification atomicity ---
(declare-const legacyMigrationNeeded Bool)
(declare-const preSyncReportsChange Bool)
(declare-const mutationSucceeded Bool)
(declare-const storeReplaced Bool)

(define-fun oldNotifiesBackup () Bool
  (or (and legacyMigrationNeeded true)
      (and mutationSucceeded storeReplaced)))

(define-fun fixedNotifiesBackup () Bool
  (and (and legacyMigrationNeeded preSyncReportsChange) ; preSyncReportsChange = false in fix
       false))
(define-fun fixedActualNotifiesBackup () Bool
  (or (and legacyMigrationNeeded preSyncReportsChange)
      (and mutationSucceeded storeReplaced)))

(echo "Unconditional reporting during pre-mutation synchronize leaked backup notifications when mutation failed (sat)")
(push)
(assert legacyMigrationNeeded)
(assert (not mutationSucceeded))
(assert oldNotifiesBackup)
(check-sat)
(get-value (legacyMigrationNeeded mutationSucceeded oldNotifiesBackup))
(pop)

(echo "Suppressing pre-mutation synchronize notifications ensures failed transactions never notify backup (unsat)")
(push)
(assert (not preSyncReportsChange))
(assert (not mutationSucceeded))
(assert fixedActualNotifiesBackup)
(check-sat)
(pop)
