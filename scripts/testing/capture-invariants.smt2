; Run with z3 scripts/testing/capture-invariants.smt2.
; Sizes are exact mathematical points, and pending requests refer to unique
; display IDs. XCTest checks AppKit layout and capture callback behavior.

(set-option :produce-models true)

; AppKit's recorded constraints fixed the root height to the previous frame
; even when a new row added required height.
(declare-const existingRow Real)
(declare-const addedRow Real)
(declare-const spacing Real)
(declare-const fittedHeight Real)
(assert (and (> existingRow 0) (> addedRow 0) (>= spacing 0)))
(define-fun requiredHeight () Real (+ existingRow addedRow spacing))

(echo "An old frame height conflicts with an additional visible row (unsat)")
(push)
(assert (>= existingRow requiredHeight))
(check-sat)
(pop)

(echo "The content's measured height leaves room for both rows (unsat)")
(push)
(assert (= fittedHeight requiredHeight))
(assert (or (< fittedHeight requiredHeight) (<= fittedHeight existingRow)))
(check-sat)
(pop)

; A bitmap readback can include a native glass surface with a hidden flag
; when the surface is still attached. Inactive docks have no attachment.
(declare-const dockHidden Bool)
(declare-const dockAttached Bool)
(declare-const glassReadback Bool)
(define-fun glassCanAppear () Bool (and glassReadback dockAttached))

(echo "A hidden but attached glass surface can appear in a bitmap readback (sat)")
(push)
(assert (and dockHidden dockAttached glassCanAppear))
(check-sat)
(pop)

(echo "Detaching inactive docks prevents the readback counterexample (unsat)")
(push)
(assert (=> dockHidden (not dockAttached)))
(assert (and dockHidden glassCanAppear))
(check-sat)
(pop)

; One axis of the dock position. Each axis has a positive inset and the
; element fits with both insets. The same reasoning applies to both axes.
(declare-const dockExtent Real)
(declare-const viewportExtent Real)
(declare-const inset Real)
(declare-const requested Real)
(assert (and (> dockExtent 0) (>= inset 0) (>= viewportExtent (+ dockExtent (* 2 inset)))))
(define-fun lastOrigin () Real (- viewportExtent dockExtent inset))
(define-fun origin () Real
  (ite (< requested inset) inset (ite (> requested lastOrigin) lastOrigin requested)))

(echo "A dock that fits retains both viewport insets after clamping (unsat)")
(push)
(assert (or (< origin inset) (> (+ origin dockExtent inset) viewportExtent)))
(check-sat)
(pop)

; CapturePipeline.collect admits up to three initially. Each completion
; releases one slot before any successor is admitted.
(declare-const pending Int)
(declare-const inflight Int)
(declare-const delivered Int)
(assert (and (>= pending 0) (<= 1 inflight) (<= inflight 3) (>= delivered 0)))
(define-fun successor () Int (ite (> pending 0) 1 0))
(define-fun nextPending () Int (- pending successor))
(define-fun nextInflight () Int (+ (- inflight 1) successor))
(define-fun nextDelivered () Int (+ delivered 1))

(echo "One completion and replacement preserve the limit and request accounting (unsat)")
(push)
(assert (or (< nextInflight 0) (> nextInflight 3) (< nextPending 0)
            (distinct (+ pending inflight delivered) (+ nextPending nextInflight nextDelivered))))
(check-sat)
(pop)

; The cross-plugin mmap gate assumes the PID-named file carries this process's
; flag. A reused PID after a crash can still have a file with a held flag.
; This model does not assert how often PID reuse occurs.
(declare-const mappedFlagHeld Bool)
(declare-const liveSession Bool)
(define-fun canBegin () Bool (not mappedFlagHeld))
(echo "A persisted held flag can block a new process with no live session (sat)")
(push)
(assert (and mappedFlagHeld (not liveSession) (not canBegin)))
(check-sat)
(get-value (mappedFlagHeld liveSession canBegin))
(pop)

; A successful cleanup before plugin loading removes the prior mapping's file.
; Both plugin versions then open the same fresh flag, initially clear.
(declare-const launchCleanupSucceeded Bool)
(define-fun firstFlagHeld () Bool (and mappedFlagHeld (not launchCleanupSucceeded)))
(define-fun ownershipIsValid ((held Bool) (requesterOwns Bool) (otherOwns Bool)) Bool
  (and (= held (or requesterOwns otherOwns)) (not (and requesterOwns otherOwns))))

(echo "Startup cleanup permits the first session regardless of the prior flag (unsat)")
(push)
(assert (and launchCleanupSucceeded (not (ownershipIsValid firstFlagHeld false false))))
(check-sat)
(pop)

; Either coordinator can be the requester. A begin can acquire a clear flag
; or reuse ownership by that coordinator. Only an idle owner clears the flag.
(declare-const flagHeld Bool)
(declare-const requesterOwns Bool)
(declare-const otherOwns Bool)
(declare-const begins Bool)
(declare-const requesterIdle Bool)
(define-fun releases () Bool (and requesterOwns requesterIdle))
(define-fun nextFlagHeld () Bool (or begins (and flagHeld (not releases))))
(define-fun nextRequesterOwns () Bool
  (ite begins (or requesterOwns (not flagHeld)) (and requesterOwns (not releases))))

(echo "Every acquire or release preserves exclusive ownership and the shared flag (unsat)")
(push)
(assert (ownershipIsValid flagHeld requesterOwns otherOwns))
(assert (not (ownershipIsValid nextFlagHeld nextRequesterOwns otherOwns)))
(check-sat)
(pop)
