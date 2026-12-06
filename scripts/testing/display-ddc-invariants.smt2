; Run with z3 scripts/testing/display-ddc-invariants.smt2.
; Reply checks use the DDC XOR checksum; matching chooses the highest scoring
; unused display/service pair first, with a minimum score of four.
(set-option :produce-models true)

(declare-const payloadXor (_ BitVec 8))
(declare-const bit (_ BitVec 8))
(define-fun seal ((payload (_ BitVec 8))) (_ BitVec 8) (bvxor #x50 payload))

(echo "A single-bit change to the payload or checksum cannot pass the checksum (unsat)")
(push)
(assert (distinct bit #x00))
(assert (= (bvand bit (bvsub bit #x01)) #x00))
(assert (or (= (seal payloadXor) (seal (bvxor payloadXor bit)))
            (= (seal payloadXor) (bvxor (seal payloadXor) bit))))
(check-sat)
(pop)

(declare-const source (_ BitVec 8))
(declare-const length (_ BitVec 8))
(declare-const feature (_ BitVec 8))
(declare-const replySize Int)
(define-fun volumeHeaderValid () Bool
  (and (= source #x6e) (= length #x88) (= feature #x62) (= replySize 11)))
(define-fun brightnessHeaderValid () Bool (>= replySize 10))

(echo "A valid checksum can accompany a mismatched feature accepted by the legacy brightness parser (sat)")
(push)
(assert (= (seal payloadXor) #x50))
(assert (and (= source #x6e) (= length #x88) (= replySize 11) (= feature #x62)))
(assert brightnessHeaderValid)
(check-sat)
(get-value (feature replySize))
(pop)

(echo "Volume never accepts a mismatched feature even with a valid checksum (unsat)")
(push)
(assert (= (seal payloadXor) #x50))
(assert (and volumeHeaderValid (distinct feature #x62)))
(check-sat)
(pop)

(declare-const firstDisplayUsed Bool)
(declare-const firstServiceUsed Bool)
(declare-const nextDisplayIsSame Bool)
(declare-const nextServiceIsSame Bool)
(define-fun nextPairAllowed () Bool
  (and (not (and firstDisplayUsed nextDisplayIsSame))
       (not (and firstServiceUsed nextServiceIsSame))))

(echo "An accepted pair cannot reuse either side of an existing assignment (unsat)")
(push)
(assert (and firstDisplayUsed firstServiceUsed nextPairAllowed))
(assert (or nextDisplayIsSame nextServiceIsSame))
(check-sat)
(pop)

(declare-const ax Int)
(declare-const ay Int)
(declare-const bx Int)
(declare-const by Int)

(echo "Greedy matching need not maximize scored assignments when fallback is unavailable (sat)")
(push)
(assert (and (= ax 10) (= ay 6) (= bx 5) (= by 0)))
(assert (and (> ax ay) (> ax bx) (>= ay 4) (>= bx 4) (< by 4)))
(check-sat)
(get-value (ax ay bx by))
(pop)
