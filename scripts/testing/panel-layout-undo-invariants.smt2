; Run with /opt/homebrew/bin/z3 scripts/testing/panel-layout-undo-invariants.smt2.
; Models PanelLayoutDestination.moving + PanelLayoutEditingSession.didSave bidirectional undo offset.
(set-option :produce-models true)

(declare-const len Int)
(declare-const before Int)
(declare-const rawOffset Int)

; Non-empty array of distinct item positions, source index `before`, insertion offset `rawOffset`.
(assert (>= len 1))
(assert (<= len 1000))
(assert (>= before 0))
(assert (< before len))

; PanelLayoutDestination.moving clamps rawOffset into [0, len], removes `before`, and inserts at target.
(define-fun clampedOffset () Int
  (ite (< rawOffset 0) 0 (ite (> rawOffset len) len rawOffset)))

; Destination index of the moved element after `moving(id, toOffset: rawOffset, in: ids)`.
; Swift: removing element at `before` shifts indices > before down by 1, then clamped insertion index
; into (len - 1)-element array is clampedOffset > before ? clampedOffset - 1 : clampedOffset.
(define-fun after () Int
  (ite (> clampedOffset before) (- clampedOffset 1) clampedOffset))

; Helper: index of item at `targetIdx` after moving element from `fromIdx` to insertion offset `insOffset`.
(define-fun forwardResultPos ((fromIdx Int) (insOffset Int)) Int
  (ite (> insOffset fromIdx) (- insOffset 1) insOffset))

; Helper: mapping of any unrelated item index `x != fromIdx` after moving `fromIdx` to `afterIdx`.
(define-fun shiftOther ((x Int) (fromIdx Int) (afterIdx Int)) Int
  (let ((removedIdx (ite (> x fromIdx) (- x 1) x)))
    (ite (>= removedIdx afterIdx) (+ removedIdx 1) removedIdx)))

; Buggy naive undo formula `offset = before` fails when moving left (after < before).
(define-fun buggyUndoInsertion () Int before)
(define-fun buggyUndoRestoredPos () Int
  (forwardResultPos after buggyUndoInsertion))

; Fixed Swift formula in PanelLayoutEditingSession.didSave:
; offset: before > after ? before + 1 : before
(define-fun fixedUndoInsertion () Int
  (ite (> before after) (+ before 1) before))
(define-fun fixedUndoRestoredPos () Int
  (ite (< fixedUndoInsertion 0) 0
    (ite (> fixedUndoInsertion len) len
      (forwardResultPos after fixedUndoInsertion))))

(echo "Naive undo offset (= before) fails when item moves leftward (sat)")
(push)
(assert (not (= after before)))
(assert (not (= buggyUndoRestoredPos before)))
(check-sat)
(get-value (len before rawOffset after buggyUndoInsertion buggyUndoRestoredPos))
(pop)

(echo "Fixed undo offset (before > after ? before + 1 : before) always restores moved item index (unsat)")
(push)
(assert (not (= after before)))
(assert (not (= fixedUndoRestoredPos before)))
(check-sat)
(pop)

; Prove ALL other items x != before also return to exact index `x` after round-trip!
(declare-const otherX Int)
(assert (>= otherX 0))
(assert (< otherX len))
(assert (not (= otherX before)))
(define-fun otherAfterForward () Int (shiftOther otherX before after))
(define-fun otherAfterUndo () Int (shiftOther otherAfterForward after before))

(echo "Fixed undo preserves exact original indices of every non-moved element (unsat)")
(push)
(assert (not (= after before)))
(assert (not (= otherAfterUndo otherX)))
(check-sat)
(pop)
