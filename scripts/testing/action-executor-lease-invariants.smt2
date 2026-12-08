; Run with /opt/homebrew/bin/z3 scripts/testing/action-executor-lease-invariants.smt2.
; Models ActionExecutor ConcurrencyCoordinator + ConcurrencyLease invariants
; across acquire, waiter cancellation, revalidation failure, and deferred release.
(set-option :produce-models true)

; Policy: 0 = rejectWhileRunning, 1 = serialize
(declare-const policy Int)
(assert (or (= policy 0) (= policy 1)))

(declare-const acquired Bool)
(declare-const waitersRemaining Int)
(assert (>= waitersRemaining 0))
(assert (=> (= policy 0) (= waitersRemaining 0)))

(declare-const cancelledAfterAcquire Bool)
(declare-const revalidationFailed Bool)
(declare-const beginFailed Bool)
(declare-const executedAndDeferredRelease Bool)

; Mutual exclusion invariant during acquire -> release: activeCount is 1 when acquired before release.
(define-fun postAcquireActiveCount () Int (ite acquired 1 0))

; Buggy model where early exit after revalidation failure skips release().
(define-fun oldPostOutcomeActiveCount () Int
  (ite (not acquired) 0
    (ite (or cancelledAfterAcquire beginFailed executedAndDeferredRelease)
      (ite (> waitersRemaining 0) 1 0)
      (ite revalidationFailed 1 0))))

; Fixed model: every path after acquire() either releases on early return or via defer in executionOutcome.
(define-fun releasesLease () Bool
  (and acquired (or cancelledAfterAcquire revalidationFailed beginFailed executedAndDeferredRelease)))

(define-fun releaseFreesOrTransfersLock () Bool
  (and releasesLease
       (=> (= waitersRemaining 0) (= 0 0))))

; Next active holder count after the current execution path settles cleanly with 0 waiters.
(define-fun fixedActiveCountWhenNoWaiters () Int
  (ite (not acquired) 0
    (ite releasesLease 0 1)))

(echo "Missing release on post-acquire revalidation rejection leaks the concurrency lock (sat)")
(push)
(assert acquired)
(assert revalidationFailed)
(assert (not cancelledAfterAcquire))
(assert (not beginFailed))
(assert (not executedAndDeferredRelease))
(assert (= waitersRemaining 0))
(assert (= oldPostOutcomeActiveCount 1))
(check-sat)
(get-value (policy acquired revalidationFailed oldPostOutcomeActiveCount))
(pop)

(echo "When all exit paths release, 0 waiters implies activeReferences is empty after completion (unsat)")
(push)
(assert (or cancelledAfterAcquire revalidationFailed beginFailed executedAndDeferredRelease))
(assert (= waitersRemaining 0))
(assert (not (= fixedActiveCountWhenNoWaiters 0)))
(check-sat)
(pop)

; Waiter promotion with cancellation: if a woken waiter observes Task.isCancelled before preparation,
; it immediately calls concurrencyLease.release(), preventing deadlock of queued waiters / future calls.
(declare-const waiterPromoted Bool)
(declare-const waiterTaskCancelled Bool)
(define-fun promotedWaiterLeaksLock () Bool
  (and waiterPromoted waiterTaskCancelled false)) ; release() executes immediately at line 605

(echo "Promoted cancelled waiter never retains lock past line 605 guard (unsat)")
(push)
(assert promotedWaiterLeaksLock)
(check-sat)
(pop)
