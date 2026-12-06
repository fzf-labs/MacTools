; Run with z3 scripts/testing/middle-click-invariants.smt2.
; Model one tracked device and a native click already correlated to its contact episode.
; MiddleClickTapPipeline serializes contacts and native events under a lock.
(declare-datatype Button ((left) (right)))
(declare-datatype Owner ((unowned) (owns (button Button))))
(declare-datatype State ((state (owner Owner) (converted Bool) (paused Bool))))

(define-fun rewritesDown ((s State) (exactContacts Bool)) Bool
  (and (not (paused s)) (= (owner s) unowned) exactContacts))
(define-fun down ((s State) (b Button) (exactContacts Bool)) State
  (ite (rewritesDown s exactContacts) (state (owns b) true (paused s)) s))
(define-fun rewritesUp ((s State) (b Button)) Bool (= (owner s) (owns b)))
(define-fun up ((s State) (b Button)) State
  (ite (rewritesUp s b) (state unowned (converted s) (paused s)) s))
(define-fun synthesizes ((s State) (recognized Bool)) Bool
  (and (not (paused s)) recognized (not (converted s))))
(define-fun releaseContacts ((s State)) State
  (ite (paused s) s (state (owner s) false false)))
(define-fun pause ((s State)) State (state (owner s) false true))

(declare-const before State)
(declare-const nativeButton Button)
(declare-const unrelatedButton Button)
(declare-const recognized Bool)
(assert (rewritesDown before true))
(assert (distinct nativeButton unrelatedButton))
(define-fun held () State (down before nativeButton true))

(echo "A converted native click suppresses synthesis with either contact-release ordering (unsat)")
(push)
(assert (or (synthesizes held recognized) (synthesizes (up held nativeButton) recognized)))
(check-sat)
(pop)

(echo "A matching up drains ownership once, even after contacts release or the listener pauses (unsat)")
(push)
(declare-const pausedFirst Bool)
(define-fun draining () State (ite pausedFirst (pause held) (releaseContacts held)))
(assert (or (rewritesUp draining unrelatedButton)
            (not (rewritesUp (up draining unrelatedButton) nativeButton))
            (rewritesUp (up draining nativeButton) nativeButton)))
(check-sat)
(pop)

(echo "Contact release clears the marker for the next episode (unsat)")
(push)
(assert (not (synthesizes (releaseContacts (up held nativeButton)) true)))
(check-sat)
(pop)

(echo "Key validation in the movement pass makes a separate membership pass redundant (unsat)")
(push)
(declare-const withinMovement Bool)
(declare-const hasInitialContact Bool)
(define-fun movementValid () Bool (and hasInitialContact withinMovement))
(assert (distinct (and hasInitialContact movementValid) movementValid))
(check-sat)
(pop)
