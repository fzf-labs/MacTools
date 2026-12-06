; Run with z3 scripts/testing/storage-explorer-invariants.smt2.
; Size equations use mathematical integers and assume a consistent scan with nonnegative,
; additive totals. The geometry equation uses exact reals. XCTest exercises the Swift
; implementation, including its floating-point layout, on concrete fixtures.

(set-option :produce-models true)

; Conservation at one level. A selected folder covers every descendant by induction on
; the parent chain. Counting only the highest selected folders makes the removed subtrees
; disjoint. The original bytes then split into visible, omitted, and removed bytes.
(declare-const visible Int)
(declare-const omitted Int)
(declare-const selectedFolder Int)
(declare-const selectedInsideFolder Int)
(declare-const otherRemoved Int)
(assert (and (>= visible 0) (>= omitted 0) (>= otherRemoved 0)
             (>= selectedInsideFolder 0) (>= selectedFolder selectedInsideFolder)))
(define-fun parentBytes () Int (+ visible omitted selectedFolder otherRemoved))
(define-fun nonnegative ((bytes Int)) Int (ite (> bytes 0) bytes 0))
(define-fun mapBytes ((removed Int)) Int
  (+ visible (nonnegative (- parentBytes removed visible))))

(echo "Legacy double-counting counterexample (sat)")
(push)
(assert (and (= visible 20) (= omitted 20) (= selectedFolder 60)
             (= selectedInsideFolder 30) (= otherRemoved 0)))
(assert (distinct (mapBytes (+ selectedFolder selectedInsideFolder otherRemoved))
                  (+ visible omitted)))
(check-sat)
(get-value (parentBytes (mapBytes (+ selectedFolder selectedInsideFolder otherRemoved))
                        (+ visible omitted)))
(pop)

(echo "Disjoint removals conserve surviving bytes (unsat)")
(push)
(assert (distinct (mapBytes (+ selectedFolder otherRemoved))
                  (- parentBytes selectedFolder otherRemoved)))
(check-sat)
(pop)

; One successful subtree removal. Every descendant directory contributes both
; a direct entry and a retained directory node to the folded count.
(declare-const removedFiles Int)
(declare-const removedDirectories Int)
(declare-const survivingFiles Int)
(declare-const survivingDirectories Int)
(assert (and (>= removedFiles 0) (> removedDirectories 0)
             (>= survivingFiles 0) (>= survivingDirectories 0)))
(define-fun removedFolded () Int (+ removedFiles (* 2 removedDirectories) (- 1)))
(define-fun survivingFolded () Int (+ 1 survivingFiles (* 2 survivingDirectories)))
(define-fun originalFolded () Int
  (+ 1 removedFiles survivingFiles (* 2 (+ removedDirectories survivingDirectories))))
(define-fun originalProgress () Int
  (+ removedFiles survivingFiles removedDirectories survivingDirectories))

(echo "Trash removal preserves surviving folded and progress counts (unsat)")
(push)
(assert (or (distinct (- originalFolded (+ removedFolded 1)) survivingFolded)
            (distinct (- originalProgress (- removedFolded (- removedDirectories 1)))
                      (+ survivingFiles survivingDirectories))))
(check-sat)
(pop)

; The size and path comparator gives each child a unique rank (smaller is better).
; Induction on the stream starts with an empty prefix. Up to capacity, insertion keeps
; all entries. At capacity, check the boundary between retained and omitted ranks.
(declare-const worst Int)
(declare-const candidate Int)
(declare-const priorOmitted Int)
(declare-const priorBetter Int)
(assert (< priorBetter worst))
(assert (> priorOmitted worst))

(echo "A skipped candidate cannot outrank the retained boundary (unsat)")
(push)
(assert (>= candidate worst))
(assert (or (< candidate worst) (< priorOmitted worst)))
(check-sat)
(pop)

(echo "Replacement leaves all retained ranks ahead of the dropped and omitted ranks (unsat)")
(push)
(assert (< candidate worst))
(assert (or (>= candidate worst) (>= candidate priorOmitted)
            (>= priorBetter worst) (>= priorBetter priorOmitted)))
(check-sat)
(pop)

; One rectangle split. The other dimension is unchanged. Each recursive call partitions
; one child rectangle, so disjointness and weight-proportional area extend to the leaves.
(declare-const extent Real)
(declare-const firstWeight Real)
(declare-const secondWeight Real)
(declare-const cut Real)
(assert (and (> extent 0) (> firstWeight 0) (> secondWeight 0)))
(define-fun weight () Real (+ firstWeight secondWeight))
(assert (= (* cut weight) (* extent firstWeight)))

(echo "A split partitions the extent in proportion to positive weights (unsat)")
(push)
(assert (or (<= cut 0) (>= cut extent)
            (distinct (* (- extent cut) weight) (* extent secondWeight))))
(check-sat)
(pop)

; For review selection, induct down each path's parent chain. At the root of
; the chain there are no selected or retained ancestors. If both selections
; cover exactly the same ancestors at the previous step, retaining only the
; highest selected paths preserves coverage of the current path.
(declare-const selectedHere Bool)
(declare-const ancestorSelected Bool)
(declare-const ancestorRetained Bool)
(define-fun retainHere () Bool (and selectedHere (not ancestorSelected)))
(assert (= ancestorSelected ancestorRetained))

(echo "Review normalization preserves coverage and removes overlaps (unsat)")
(push)
(assert (or (distinct (or selectedHere ancestorSelected) (or retainHere ancestorRetained))
            (and retainHere ancestorRetained)))
(check-sat)
(pop)

(declare-const droppedHere Bool)
(declare-const ancestorDropped Bool)

(echo "Normalizing the old basket before a drop preserves the final selection (unsat)")
(push)
(assert (distinct
  (and (or selectedHere droppedHere) (not (or ancestorSelected ancestorDropped)))
  (and (or retainHere droppedHere) (not (or ancestorRetained ancestorDropped)))))
(check-sat)
(pop)
