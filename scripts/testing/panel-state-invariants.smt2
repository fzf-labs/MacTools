; Run with z3 scripts/testing/panel-state-invariants.smt2.
; The visibility model treats each item key independently. Copies share a key.
; XCTest checks the Swift callback order and synchronous reentry.

(set-option :produce-models true)

(declare-const delivered Bool)
(declare-const desired Bool)
(define-fun open () Bool (and desired (not delivered)))
(define-fun close () Bool (and delivered (not desired)))
(define-fun committed () Bool (ite open true (ite close false delivered)))

(echo "A stable transition batch agrees with desired visibility without duplicate notifications (unsat)")
(push)
(assert (or (distinct committed desired) (and open close)
            (and (= delivered desired) (or open close))))
(check-sat)
(pop)

; A callback can change the desired state of another item before its turn.
; Two targets for that item yield a counterexample if a pending batch is used
; after its target changed. The implementation invalidates that batch.
(declare-const newDesired Bool)
(echo "Reentrant counterexample for unchecked batching (sat)")
(push)
(assert (and open (not newDesired)))
(assert (distinct committed newDesired))
(check-sat)
(get-value (delivered desired newDesired committed))
(pop)

(echo "A pending batch stays correct while its target is unchanged (unsat)")
(push)
(assert (= desired newDesired))
(assert (distinct committed newDesired))
(check-sat)
(pop)

; Suppression for a plugin is removed only after it has been discovered and
; had its complete current snapshot acknowledged in the stored configuration.
(declare-const suppressed Bool)
(declare-const discovered Bool)
(declare-const hasUnacknowledgedItem Bool)
(define-fun retainedSuppression () Bool
  (and suppressed (not (and discovered (not hasUnacknowledgedItem)))))

(echo "Discovery and durable item acknowledgement are necessary and sufficient to release suppression (unsat)")
(push)
(assert (distinct retainedSuppression
  (and suppressed (or (not discovered) hasUnacknowledgedItem))))
(check-sat)
(pop)

; For a placement ID in normalization order, keep the first valid record.
; After it has been accepted, duplicates cannot alter its payload. The
; sentinel -1 represents the absence of a valid record so far.
(declare-const firstValid Bool)
(declare-const secondValid Bool)
(declare-const firstPayload Int)
(declare-const secondPayload Int)
(assert (and (>= firstPayload 0) (>= secondPayload 0)))
(define-fun choose ((retained Int) (valid Bool) (payload Int)) Int
  (ite (and (= retained (- 1)) valid) payload retained))
(define-fun normalizedPlacement () Int
  (choose (choose (- 1) firstValid firstPayload) secondValid secondPayload))

(echo "Normalization retains the first valid placement and preserves it on a second pass (unsat)")
(push)
(assert (or (distinct normalizedPlacement
    (ite firstValid firstPayload (ite secondValid secondPayload (- 1))))
    (distinct (choose (- 1) (>= normalizedPlacement 0) normalizedPlacement) normalizedPlacement)))
(check-sat)
(pop)
