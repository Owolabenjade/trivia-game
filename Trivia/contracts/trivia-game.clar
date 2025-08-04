;; Trivia Game Smart Contract
;; A decentralized trivia game where players can participate in rounds and earn STX rewards

;; ===========================================
;; CONSTANTS
;; ===========================================

(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-answered (err u102))
(define-constant err-round-ended (err u103))
(define-constant err-insufficient-payment (err u104))
(define-constant err-round-not-ended (err u105))
(define-constant err-invalid-round (err u106))
(define-constant err-no-prize-to-claim (err u107))
;; Constants for additional error codes
(define-constant err-invalid-question (err u400))
(define-constant err-invalid-answer (err u401))
(define-constant err-invalid-duration (err u402))
(define-constant err-empty-answer (err u403))
(define-constant err-already-finalized (err u404))
(define-constant err-answer-already-checked (err u405))
(define-constant err-invalid-fee (err u406))
(define-constant err-insufficient-contract-balance (err u407))

;; ===========================================
;; DATA VARIABLES
;; ===========================================

(define-data-var next-round-id uint u1)
(define-data-var entry-fee uint u1000000) ;; 1 STX in microSTX
(define-data-var contract-balance uint u0)

;; ===========================================
;; DATA MAPS
;; ===========================================

(define-map trivia-rounds 
  { round-id: uint }
  {
    question: (string-ascii 200),
    correct-answer: (string-ascii 100),
    creator: principal,
    start-block: uint,
    end-block: uint,
    total-prize: uint,
    total-participants: uint,
    winners-count: uint,
    is-ended: bool,
    is-finalized: bool
  }
)

(define-map player-answers
  { round-id: uint, player: principal }
  { 
    answer: (string-ascii 100),
    submitted-at: uint,
    is-correct: (optional bool),
    prize-claimed: bool
  }
)

(define-map round-winners
  { round-id: uint }
  { 
    winners: (list 100 principal),
    prize-per-winner: uint
  }
)

(define-map player-stats
  { player: principal }
  {
    games-played: uint,
    games-won: uint,
    total-earnings: uint,
    current-streak: uint,
    best-streak: uint
  }
)

;; ===========================================
;; READ-ONLY FUNCTIONS
;; ===========================================

(define-read-only (get-round (round-id uint))
  (map-get? trivia-rounds { round-id: round-id })
)

(define-read-only (get-round-question (round-id uint))
  (match (get-round round-id)
    round-data (some {
      question: (get question round-data),
      creator: (get creator round-data),
      end-block: (get end-block round-data),
      total-prize: (get total-prize round-data),
      total-participants: (get total-participants round-data),
      is-ended: (get is-ended round-data)
    })
    none
  )
)

(define-read-only (get-player-answer (round-id uint) (player principal))
  (map-get? player-answers { round-id: round-id, player: player })
)

(define-read-only (get-round-winners (round-id uint))
  (map-get? round-winners { round-id: round-id })
)

(define-read-only (get-player-stats (player principal))
  (default-to 
    { games-played: u0, games-won: u0, total-earnings: u0, current-streak: u0, best-streak: u0 }
    (map-get? player-stats { player: player })
  )
)

(define-read-only (get-current-round-id)
  (- (var-get next-round-id) u1)
)

(define-read-only (get-next-round-id)
  (var-get next-round-id)
)

(define-read-only (get-entry-fee)
  (var-get entry-fee)
)

(define-read-only (get-contract-balance)
  (stx-get-balance (as-contract tx-sender))
)

(define-read-only (is-round-active (round-id uint))
  (match (get-round round-id)
    round-data (and 
      (>= block-height (get start-block round-data))
      (< block-height (get end-block round-data))
      (not (get is-ended round-data))
    )
    false
  )
)

(define-read-only (can-claim-prize (round-id uint) (player principal))
  (match (get-player-answer round-id player)
    answer-data (and
      (is-some (get is-correct answer-data))
      (is-eq (unwrap-panic (get is-correct answer-data)) true)
      (not (get prize-claimed answer-data))
    )
    false
  )
)

;; ===========================================
;; PRIVATE FUNCTIONS
;; ===========================================

(define-private (update-player-stats (player principal) (won bool) (earnings uint))
  (let ((current-stats (get-player-stats player)))
    (let ((new-streak (if won (+ (get current-streak current-stats) u1) u0)))
      (map-set player-stats
        { player: player }
        {
          games-played: (+ (get games-played current-stats) u1),
          games-won: (if won (+ (get games-won current-stats) u1) (get games-won current-stats)),
          total-earnings: (+ (get total-earnings current-stats) earnings),
          current-streak: new-streak,
          best-streak: (if (> new-streak (get best-streak current-stats)) 
                         new-streak 
                         (get best-streak current-stats))
        }
      )
    )
  )
)

(define-private (calculate-winners (round-id uint))
  (match (get-round round-id)
    round-data (begin
      ;; This is a simplified winner calculation - in practice you'd iterate through all participants
      ;; For this implementation, we'll mark it as ready for prize claiming
      (map-set trivia-rounds
        { round-id: round-id }
        (merge round-data { is-finalized: true })
      )
      true
    )
    false
  )
)

(define-private (string-equal (str1 (string-ascii 100)) (str2 (string-ascii 100)))
  (is-eq str1 str2)
)

;; ===========================================
;; PUBLIC FUNCTIONS
;; ===========================================

(define-public (create-round (question (string-ascii 200)) (correct-answer (string-ascii 100)) (duration-blocks uint))
  (let ((round-id (var-get next-round-id)))
    (asserts! (> duration-blocks u0) err-invalid-duration)
    (asserts! (> (len question) u0) err-invalid-question)
    (asserts! (> (len correct-answer) u0) err-invalid-answer)
    
    ;; Creator pays initial prize pool
    (try! (stx-transfer? (var-get entry-fee) tx-sender (as-contract tx-sender)))
    
    ;; Create the round
    (map-set trivia-rounds
      { round-id: round-id }
      {
        question: question,
        correct-answer: correct-answer,
        creator: tx-sender,
        start-block: block-height,
        end-block: (+ block-height duration-blocks),
        total-prize: (var-get entry-fee),
        total-participants: u0,
        winners-count: u0,
        is-ended: false,
        is-finalized: false
      }
    )
    
    ;; Increment round counter
    (var-set next-round-id (+ round-id u1))
    
    (ok round-id)
  )
)

(define-public (submit-answer (round-id uint) (answer (string-ascii 100)))
  (let ((round-data (unwrap! (get-round round-id) err-not-found)))
    ;; Validate round is active
    (asserts! (is-round-active round-id) err-round-ended)
    (asserts! (is-none (get-player-answer round-id tx-sender)) err-already-answered)
    (asserts! (> (len answer) u0) err-empty-answer)
    
    ;; Player pays entry fee
    (try! (stx-transfer? (var-get entry-fee) tx-sender (as-contract tx-sender)))
    
    ;; Update round prize pool and participant count
    (map-set trivia-rounds
      { round-id: round-id }
      (merge round-data { 
        total-prize: (+ (get total-prize round-data) (var-get entry-fee)),
        total-participants: (+ (get total-participants round-data) u1)
      })
    )
    
    ;; Record player's answer
    (map-set player-answers
      { round-id: round-id, player: tx-sender }
      { 
        answer: answer, 
        submitted-at: block-height,
        is-correct: none,
        prize-claimed: false
      }
    )
    
    (ok true)
  )
)

(define-public (end-round (round-id uint))
  (let ((round-data (unwrap! (get-round round-id) err-not-found)))
    (asserts! (>= block-height (get end-block round-data)) err-round-not-ended)
    (asserts! (not (get is-ended round-data)) err-round-ended)
    
    ;; Mark round as ended
    (map-set trivia-rounds
      { round-id: round-id }
      (merge round-data { is-ended: true })
    )
    
    ;; Calculate winners (simplified for this implementation)
    (calculate-winners round-id)
    
    (ok true)
  )
)

(define-public (finalize-round (round-id uint))
  (let ((round-data (unwrap! (get-round round-id) err-not-found)))
    (asserts! (get is-ended round-data) err-round-not-ended)
    (asserts! (not (get is-finalized round-data)) err-already-finalized)
    
    ;; This function would typically iterate through all answers and mark correct ones
    ;; For simplicity, we'll just mark it as finalized
    (map-set trivia-rounds
      { round-id: round-id }
      (merge round-data { is-finalized: true })
    )
    
    (ok true)
  )
)

(define-public (check-answer (round-id uint) (player principal))
  (let (
    (round-data (unwrap! (get-round round-id) err-not-found))
    (answer-data (unwrap! (get-player-answer round-id player) err-not-found))
  )
    (asserts! (get is-ended round-data) err-round-not-ended)
    (asserts! (is-none (get is-correct answer-data)) err-answer-already-checked)
    
    ;; Check if answer is correct
    (let ((is-correct (string-equal (get answer answer-data) (get correct-answer round-data))))
      ;; Update answer record with correctness
      (map-set player-answers
        { round-id: round-id, player: player }
        (merge answer-data { is-correct: (some is-correct) })
      )
      
      ;; Update player stats
      (update-player-stats player is-correct u0)
      
      (ok is-correct)
    )
  )
)

(define-public (claim-prize (round-id uint))
  (let (
    (round-data (unwrap! (get-round round-id) err-not-found))
    (answer-data (unwrap! (get-player-answer round-id tx-sender) err-not-found))
  )
    (asserts! (get is-finalized round-data) err-round-not-ended)
    (asserts! (can-claim-prize round-id tx-sender) err-no-prize-to-claim)
    
    ;; Calculate prize amount (simplified - equal distribution among winners)
    (let (
      (total-prize (get total-prize round-data))
      (participants (get total-participants round-data))
      ;; Simple calculation - in reality you'd count actual winners
      (prize-amount (if (> participants u0) (/ total-prize u2) u0)) ;; Assume 50% win rate for demo
    )
      
      ;; Transfer prize to winner
      (try! (as-contract (stx-transfer? prize-amount tx-sender tx-sender)))
      
      ;; Mark prize as claimed
      (map-set player-answers
        { round-id: round-id, player: tx-sender }
        (merge answer-data { prize-claimed: true })
      )
      
      ;; Update player stats with earnings
      (let ((current-stats (get-player-stats tx-sender)))
        (map-set player-stats
          { player: tx-sender }
          (merge current-stats { 
            total-earnings: (+ (get total-earnings current-stats) prize-amount) 
          })
        )
      )
      
      (ok prize-amount)
    )
  )
)

;; ===========================================
;; ADMIN FUNCTIONS
;; ===========================================

(define-public (set-entry-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-fee u0) err-invalid-fee)
    (var-set entry-fee new-fee)
    (ok true)
  )
)

(define-public (emergency-end-round (round-id uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (let ((round-data (unwrap! (get-round round-id) err-not-found)))
      (map-set trivia-rounds
        { round-id: round-id }
        (merge round-data { is-ended: true, is-finalized: true })
      )
      (ok true)
    )
  )
)

(define-public (withdraw-contract-balance (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (let ((current-balance (stx-get-balance (as-contract tx-sender))))
      (asserts! (<= amount current-balance) err-insufficient-contract-balance)
      (try! (as-contract (stx-transfer? amount tx-sender contract-owner)))
      (ok amount)
    )
  )
)