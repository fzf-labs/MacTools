; Run with z3 scripts/testing/plugin-command-runner-invariants.smt2.
; A process-group lease keeps the exited leader's PID reserved until reaping.
(set-option :produce-models true)

(declare-const leaderReady Bool)
(declare-const waitingTaskCancelled Bool)
(define-fun oldSavedScriptLaunch () Bool leaderReady)
(define-fun launches () Bool (and leaderReady (not waitingTaskCancelled)))

(echo "The old saved script runner could spawn after cancellation was requested (sat)")
(push)
(assert (and waitingTaskCancelled oldSavedScriptLaunch))
(check-sat)
(get-value (leaderReady waitingTaskCancelled))
(pop)

(echo "Cancellation observed before the launch claim prevents spawning (unsat)")
(push)
(assert (and waitingTaskCancelled launches))
(check-sat)
(pop)

(declare-const leaderExited Bool)
(declare-const censusAvailable Bool)
(declare-const liveDescendants Int)
(declare-const forcedKillSent Bool)
(assert (>= liveDescendants 0))
(define-fun needsGroupCleanup () Bool
  (and leaderExited (not forcedKillSent)
       (or (not censusAvailable) (> liveDescendants 0))))
(define-fun canFinishGroup () Bool (and leaderExited (not needsGroupCleanup)))

(echo "The old grace delay ran even after a leader exited with no descendants (sat)")
(push)
(assert (and leaderExited censusAvailable (= liveDescendants 0) (not forcedKillSent)))
(check-sat)
(get-value (leaderExited liveDescendants))
(pop)

(echo "An available empty census allows cleanup to finish without escalation (unsat)")
(push)
(assert (and leaderExited censusAvailable (= liveDescendants 0) needsGroupCleanup))
(check-sat)
(pop)

(echo "An unknown or nonempty census needs escalation before group cleanup can finish (unsat)")
(push)
(assert (and (not forcedKillSent)
             (or (not censusAvailable) (> liveDescendants 0))
             canFinishGroup))
(check-sat)
(pop)

; Pipe ends are allocated above the standard descriptors. The child's
; stdout and stderr actions duplicate only its own writers to 1 and 2.
(declare-const foreignDescriptor Int)
(declare-const explicitlyInherited Bool)
(assert (> foreignDescriptor 2))
(assert (not explicitlyInherited))
(define-fun oldChildRetainsForeignDescriptor () Bool true)
(define-fun childRetainsForeignDescriptor () Bool
  (or (<= foreignDescriptor 2) explicitlyInherited))

(echo "The old launch could retain an unrelated pipe writer (sat)")
(push)
(assert oldChildRetainsForeignDescriptor)
(check-sat)
(get-value (foreignDescriptor))
(pop)

(echo "Unlisted pipe descriptors are closed in a new child (unsat)")
(push)
(assert childRetainsForeignDescriptor)
(check-sat)
(pop)

; On platforms where pipe creation and setting FD_CLOEXEC are separate,
; a different launcher must also opt in to descriptor isolation.
(declare-const pipeMarkedCloseOnExec Bool)
(declare-const otherLaunchRestrictsDescriptors Bool)
(define-fun otherChildInheritsNewPipe () Bool
  (and (not pipeMarkedCloseOnExec) (not otherLaunchRestrictsDescriptors)))

(echo "An unrelated legacy spawn can still interleave before a pipe is marked close-on-exec (sat)")
(push)
(assert otherChildInheritsNewPipe)
(check-sat)
(get-value (pipeMarkedCloseOnExec otherLaunchRestrictsDescriptors))
(pop)

(declare-const limit Int)
(declare-const captured Int)
(declare-const readCount Int)
(assert (and (<= 0 captured limit) (> readCount 0)))
(define-fun remaining () Int (- limit captured))
(define-fun copied () Int (ite (< readCount remaining) readCount remaining))

(echo "Each append preserves the stream byte bound and admits exactly its remaining prefix (unsat)")
(push)
(assert (or (< copied 0)
            (> copied readCount)
            (> (+ captured copied) limit)
            (and (< copied readCount) (< (+ captured copied) limit))))
(check-sat)
(pop)
