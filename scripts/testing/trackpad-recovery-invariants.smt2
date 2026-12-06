; Run with z3 scripts/testing/trackpad-recovery-invariants.smt2.
; Zero means no active observation or work item. Positive values represent unique identities.
; Main-actor delivery serializes these transitions. C callbacks may arrive in any order.
; DispatchWorkItem cancellation prevents the body of an obsolete queued job from executing.
(declare-datatype State ((state (observation Int) (pending Int))))
(define-fun stopped () State (state 0 0))
(define-fun wellFormed ((s State)) Bool
  (and (>= (observation s) 0) (>= (pending s) 0)
       (=> (= (observation s) 0) (= (pending s) 0))))
(define-fun start ((s State) (fresh Int)) State
  (ite (= (observation s) 0) (state fresh 0) s))
(define-fun deliver ((s State) (source Int) (job Int)) State
  (ite (and (> source 0) (= (observation s) source)) (state source job) s))
(define-fun canRun ((s State) (job Int)) Bool
  (and (> job 0) (= job (pending s))))
(define-fun finish ((s State) (job Int)) State
  (ite (canRun s job) (state (observation s) 0) s))

(declare-const before State)
(declare-const oldSource Int)
(declare-const freshSource Int)
(declare-const firstJob Int)
(declare-const nextJob Int)
(assert (wellFormed before))
(assert (and (> oldSource 0) (> freshSource oldSource)))
(assert (and (> firstJob 0) (> nextJob firstJob)))

(echo "A queued callback to a live owner can restart the old implementation after stop (sat)")
(push)
(declare-const ownerStillAlive Bool)
(declare-const inputPaused Bool)
(assert ownerStillAlive)
(assert (not inputPaused))
(define-fun oldAfterStop () State
  (ite (and ownerStillAlive (not inputPaused)) (state 0 nextJob) stopped))
(assert (canRun oldAfterStop nextJob))
(check-sat)
(get-value (ownerStillAlive inputPaused oldAfterStop))
(pop)

(echo "Start, delivery, and completion preserve the inactive-state invariant (unsat)")
(push)
(assert (or (not (wellFormed stopped))
            (not (wellFormed (start before freshSource)))
            (not (wellFormed (deliver before oldSource nextJob)))
            (not (wellFormed (finish before firstJob)))))
(check-sat)
(pop)

(echo "After stop, neither pending work nor notifications from that observation can run (unsat)")
(push)
(define-fun afterStop () State (deliver stopped oldSource nextJob))
(assert (or (canRun afterStop firstJob) (canRun afterStop nextJob)))
(check-sat)
(pop)

(echo "An old notification cannot displace a pending restart in a new observation (unsat)")
(push)
(define-fun newPending () State (deliver (start stopped freshSource) freshSource firstJob))
(assert (distinct (deliver newPending oldSource nextJob) newPending))
(check-sat)
(pop)

(echo "A burst leaves its latest job runnable once, even when an older job reaches the queue (unsat)")
(push)
(define-fun replaced () State
  (deliver (deliver (start stopped freshSource) freshSource firstJob) freshSource nextJob))
(assert (or (canRun replaced firstJob)
            (not (canRun (finish replaced firstJob) nextJob))
            (canRun (finish replaced nextJob) nextJob)))
(check-sat)
(pop)
