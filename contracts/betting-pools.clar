;; betting-pools
;; Manages community-owned betting pools with transparent odds calculation algorithms,
;; handles bet placement and position management with fair market mechanisms,
;; processes automated payouts based on verified sports outcome data,
;; and maintains betting history and performance analytics for participants.

;; constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-POOL-NOT-FOUND (err u101))
(define-constant ERR-POOL-CLOSED (err u102))
(define-constant ERR-INVALID-AMOUNT (err u103))
(define-constant ERR-INSUFFICIENT-FUNDS (err u104))
(define-constant ERR-BET-NOT-FOUND (err u105))
(define-constant ERR-ALREADY-SETTLED (err u106))
(define-constant ERR-POOL-NOT-SETTLED (err u107))
(define-constant ERR-INVALID-OUTCOME (err u108))
(define-constant ERR-POOL-ACTIVE (err u109))

(define-constant MIN-BET-AMOUNT u1000000) ;; 1 STX minimum
(define-constant MAX-OUTCOMES u10)
(define-constant PLATFORM-FEE-BPS u250) ;; 2.5% platform fee

;; data maps and vars
(define-map betting-pools
  { pool-id: uint }
  {
    creator: principal,
    title: (string-ascii 100),
    description: (string-utf8 500),
    outcomes: (list 10 (string-ascii 50)),
    total-pool: uint,
    outcome-pools: (list 10 uint),
    is-active: bool,
    is-settled: bool,
    winning-outcome: (optional uint),
    created-at: uint,
    event-time: uint,
    settlement-time: (optional uint)
  }
)

(define-map user-bets
  { pool-id: uint, user: principal, bet-id: uint }
  {
    outcome: uint,
    amount: uint,
    odds: uint,
    potential-payout: uint,
    claimed: bool,
    timestamp: uint
  }
)

(define-map pool-analytics
  { pool-id: uint }
  {
    total-bets: uint,
    unique-bettors: uint,
    total-volume: uint,
    average-bet: uint,
    highest-bet: uint
  }
)

(define-map user-pool-stats
  { pool-id: uint, user: principal }
  {
    total-bets: uint,
    total-amount: uint,
    outcomes-bet: (list 10 uint)
  }
)

(define-data-var next-pool-id uint u1)
(define-data-var next-bet-id uint u1)
(define-data-var total-pools-created uint u0)
(define-data-var total-volume uint u0)
(define-data-var platform-fees-collected uint u0)

;; private functions
(define-private (calculate-odds (pool-id uint) (outcome uint))
  (let (
    (pool-data (unwrap! (map-get? betting-pools { pool-id: pool-id }) (err u404)))
    (total-pool (get total-pool pool-data))
    (outcome-pools (get outcome-pools pool-data))
    (outcome-pool (default-to u0 (element-at? outcome-pools outcome)))
  )
    (if (is-eq outcome-pool u0)
      (ok u200) ;; Default odds if no bets on outcome
      (ok (/ (* total-pool u100) outcome-pool))
    )
  )
)

(define-private (update-outcome-pool (pool-id uint) (outcome uint) (amount uint))
  (let (
    (pool-data (unwrap! (map-get? betting-pools { pool-id: pool-id }) (err u404)))
    (current-pools (get outcome-pools pool-data))
    (current-amount (unwrap! (element-at? current-pools outcome) (err u404)))
    (new-amount (+ current-amount amount))
  )
    ;; Create new outcome pools list by updating the specific outcome
    (let (
      (new-pools 
        (if (is-eq outcome u0) (list new-amount (default-to u0 (element-at? current-pools u1)) (default-to u0 (element-at? current-pools u2)) (default-to u0 (element-at? current-pools u3)) (default-to u0 (element-at? current-pools u4)) (default-to u0 (element-at? current-pools u5)) (default-to u0 (element-at? current-pools u6)) (default-to u0 (element-at? current-pools u7)) (default-to u0 (element-at? current-pools u8)) (default-to u0 (element-at? current-pools u9)))
        (if (is-eq outcome u1) (list (default-to u0 (element-at? current-pools u0)) new-amount (default-to u0 (element-at? current-pools u2)) (default-to u0 (element-at? current-pools u3)) (default-to u0 (element-at? current-pools u4)) (default-to u0 (element-at? current-pools u5)) (default-to u0 (element-at? current-pools u6)) (default-to u0 (element-at? current-pools u7)) (default-to u0 (element-at? current-pools u8)) (default-to u0 (element-at? current-pools u9)))
        (if (is-eq outcome u2) (list (default-to u0 (element-at? current-pools u0)) (default-to u0 (element-at? current-pools u1)) new-amount (default-to u0 (element-at? current-pools u3)) (default-to u0 (element-at? current-pools u4)) (default-to u0 (element-at? current-pools u5)) (default-to u0 (element-at? current-pools u6)) (default-to u0 (element-at? current-pools u7)) (default-to u0 (element-at? current-pools u8)) (default-to u0 (element-at? current-pools u9)))
        current-pools)))
      )
    )
      (ok (map-set betting-pools
        { pool-id: pool-id }
        (merge pool-data {
          total-pool: (+ (get total-pool pool-data) amount),
          outcome-pools: new-pools
        })
      ))
    )
  )
)

(define-private (calculate-platform-fee (amount uint))
  (/ (* amount PLATFORM-FEE-BPS) u10000)
)

(define-private (update-pool-analytics (pool-id uint) (bet-amount uint))
  (let (
    (current-analytics (default-to
      { total-bets: u0, unique-bettors: u0, total-volume: u0, average-bet: u0, highest-bet: u0 }
      (map-get? pool-analytics { pool-id: pool-id })
    ))
  )
    (ok (map-set pool-analytics
      { pool-id: pool-id }
      {
        total-bets: (+ (get total-bets current-analytics) u1),
        unique-bettors: (get unique-bettors current-analytics), ;; Updated separately
        total-volume: (+ (get total-volume current-analytics) bet-amount),
        average-bet: (/ (+ (get total-volume current-analytics) bet-amount)
                       (+ (get total-bets current-analytics) u1)),
        highest-bet: (if (> bet-amount (get highest-bet current-analytics))
                        bet-amount
                        (get highest-bet current-analytics))
      }
    ))
  )
)

;; public functions
(define-public (create-betting-pool
  (title (string-ascii 100))
  (description (string-utf8 500))
  (outcomes (list 10 (string-ascii 50)))
  (event-time uint)
)
  (let (
    (pool-id (var-get next-pool-id))
    (outcome-count (len outcomes))
  )
    (asserts! (> outcome-count u1) ERR-INVALID-OUTCOME)
    (asserts! (<= outcome-count MAX-OUTCOMES) ERR-INVALID-OUTCOME)
    (asserts! (> event-time stacks-block-height) ERR-INVALID-AMOUNT)
    
    (map-set betting-pools
      { pool-id: pool-id }
      {
        creator: tx-sender,
        title: title,
        description: description,
        outcomes: outcomes,
        total-pool: u0,
        outcome-pools: (list u0 u0 u0 u0 u0 u0 u0 u0 u0 u0),
        is-active: true,
        is-settled: false,
        winning-outcome: none,
        created-at: stacks-block-height,
        event-time: event-time,
        settlement-time: none
      }
    )
    
    (var-set next-pool-id (+ pool-id u1))
    (var-set total-pools-created (+ (var-get total-pools-created) u1))
    
    (ok pool-id)
  )
)

(define-public (place-bet (pool-id uint) (outcome uint) (amount uint))
  (let (
    (pool-data (unwrap! (map-get? betting-pools { pool-id: pool-id }) ERR-POOL-NOT-FOUND))
    (bet-id (var-get next-bet-id))
    (platform-fee (calculate-platform-fee amount))
    (net-amount (- amount platform-fee))
    (current-odds (unwrap! (calculate-odds pool-id outcome) ERR-INVALID-OUTCOME))
    (potential-payout (* net-amount (/ current-odds u100)))
  )
    (asserts! (get is-active pool-data) ERR-POOL-CLOSED)
    (asserts! (not (get is-settled pool-data)) ERR-ALREADY-SETTLED)
    (asserts! (>= amount MIN-BET-AMOUNT) ERR-INVALID-AMOUNT)
    (asserts! (< outcome (len (get outcomes pool-data))) ERR-INVALID-OUTCOME)
    (asserts! (< stacks-block-height (get event-time pool-data)) ERR-POOL-CLOSED)
    
    ;; Transfer bet amount from user
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Store bet information
    (map-set user-bets
      { pool-id: pool-id, user: tx-sender, bet-id: bet-id }
      {
        outcome: outcome,
        amount: net-amount,
        odds: current-odds,
        potential-payout: potential-payout,
        claimed: false,
        timestamp: stacks-block-height
      }
    )
    
    ;; Update pool data and analytics
    (unwrap-panic (update-outcome-pool pool-id outcome net-amount))
    (unwrap-panic (update-pool-analytics pool-id amount))
    
    ;; Update global stats
    (var-set next-bet-id (+ bet-id u1))
    (var-set total-volume (+ (var-get total-volume) amount))
    (var-set platform-fees-collected (+ (var-get platform-fees-collected) platform-fee))
    
    (ok bet-id)
  )
)

(define-public (settle-pool (pool-id uint) (winning-outcome uint))
  (let (
    (pool-data (unwrap! (map-get? betting-pools { pool-id: pool-id }) ERR-POOL-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-settled pool-data)) ERR-ALREADY-SETTLED)
    (asserts! (< winning-outcome (len (get outcomes pool-data))) ERR-INVALID-OUTCOME)
    
    (map-set betting-pools
      { pool-id: pool-id }
      (merge pool-data {
        is-settled: true,
        is-active: false,
        winning-outcome: (some winning-outcome),
        settlement-time: (some stacks-block-height)
      })
    )
    
    (ok true)
  )
)

(define-public (claim-winnings (pool-id uint) (bet-id uint))
  (let (
    (pool-data (unwrap! (map-get? betting-pools { pool-id: pool-id }) ERR-POOL-NOT-FOUND))
    (bet-data (unwrap! (map-get? user-bets { pool-id: pool-id, user: tx-sender, bet-id: bet-id }) ERR-BET-NOT-FOUND))
    (winning-outcome (unwrap! (get winning-outcome pool-data) ERR-POOL-NOT-SETTLED))
    (total-pool (get total-pool pool-data))
    (winning-pool (default-to u1 (element-at? (get outcome-pools pool-data) winning-outcome)))
    (payout (if (is-eq (get outcome bet-data) winning-outcome)
               (/ (* (get amount bet-data) total-pool) winning-pool)
               u0))
  )
    (asserts! (get is-settled pool-data) ERR-POOL-NOT-SETTLED)
    (asserts! (not (get claimed bet-data)) ERR-ALREADY-SETTLED)
    (asserts! (> payout u0) ERR-INSUFFICIENT-FUNDS)
    
    ;; Mark bet as claimed
    (map-set user-bets
      { pool-id: pool-id, user: tx-sender, bet-id: bet-id }
      (merge bet-data { claimed: true })
    )
    
    ;; Transfer winnings
    (try! (as-contract (stx-transfer? payout tx-sender tx-sender)))
    
    (ok payout)
  )
)

;; Read-only functions
(define-read-only (get-pool-info (pool-id uint))
  (map-get? betting-pools { pool-id: pool-id })
)

(define-read-only (get-bet-info (pool-id uint) (user principal) (bet-id uint))
  (map-get? user-bets { pool-id: pool-id, user: user, bet-id: bet-id })
)

(define-read-only (get-current-odds (pool-id uint) (outcome uint))
  (calculate-odds pool-id outcome)
)

(define-read-only (get-pool-analytics (pool-id uint))
  (map-get? pool-analytics { pool-id: pool-id })
)

(define-read-only (get-platform-stats)
  {
    total-pools: (var-get total-pools-created),
    total-volume: (var-get total-volume),
    platform-fees: (var-get platform-fees-collected),
    next-pool-id: (var-get next-pool-id)
  }
)
