; Run with /opt/homebrew/bin/z3 scripts/testing/automation-delivery-invariants.smt2.
; Models AutomationRuntime deduplication watermark under out-of-order event arrivals.
(set-option :produce-models true)

(declare-const window Int)
(declare-const t1 Int)
(declare-const t2 Int)
(declare-const t3 Int)

(assert (> window 0))
; Event 1 arrives at t1; Event 2 arrives out-of-order with t2 < t1;
; Event 3 is a duplicate arriving shortly after t1 within [t1, t1 + window).
(assert (< t2 t1))
(assert (>= t3 t1))
(assert (< t3 (+ t1 window)))

; Helper: shouldSuppress(prev, now) is (now >= prev) && (now - prev < window).
(define-fun suppresses ((prev Int) (now Int)) Bool
  (and (>= now prev) (< (- now prev) window)))

; Old code set lastDelivery[key] = t2 unconditionally even when t2 < t1.
(define-fun oldWatermarkAfterT2 () Int t2)
; Fixed code preserves monotonic forward watermark max(t1, t2).
(define-fun fixedWatermarkAfterT2 () Int (ite (> t1 t2) t1 t2))

(echo "Out-of-order older event reset watermark in old code, letting duplicate t3 fire (sat)")
(push)
(assert (not (suppresses oldWatermarkAfterT2 t3)))
(check-sat)
(get-value (window t1 t2 t3 oldWatermarkAfterT2))
(pop)

(echo "Monotonic watermark keeps duplicate t3 in [t1, t1 + window) suppressed (unsat)")
(push)
(assert (not (suppresses fixedWatermarkAfterT2 t3)))
(check-sat)
(pop)
