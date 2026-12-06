; Run with z3 scripts/testing/display-brightness-invariants.smt2.
; Model observations that returned a finite hardware value. Backend and
; display identity are represented by sameDisplay.
(set-option :produce-models true)

(declare-const pendingAtStart Bool)
(declare-const pendingAtFinish Bool)
(declare-const revisionAtStart Int)
(declare-const revisionAtFinish Int)
(declare-const sameDisplay Bool)
(declare-const connectedAtFinish Bool)
(define-fun sameRevision () Bool (= revisionAtStart revisionAtFinish))
(define-fun canReturnObservation () Bool (and sameRevision sameDisplay connectedAtFinish))
(define-fun previousReadback () Bool (and canReturnObservation (not pendingAtFinish)))
(define-fun verifiedReadback () Bool (and previousReadback (not pendingAtStart)))

(echo "A write already pending when the read starts may finish during a previously verified read (sat)")
(push)
(assert (and previousReadback pendingAtStart))
(check-sat)
(get-value (pendingAtStart pendingAtFinish sameRevision))
(pop)

(echo "No read can verify a write overlapping its start or finish (unsat)")
(push)
(assert verifiedReadback)
(assert (or pendingAtStart pendingAtFinish))
(check-sat)
(pop)

(echo "A new write, a replaced display, or a disconnected display invalidates the observation (unsat)")
(push)
(assert canReturnObservation)
(assert (or (not sameRevision) (not sameDisplay) (not connectedAtFinish)))
(check-sat)
(pop)
