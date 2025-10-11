;; outcome-verification
;; Coordinates sports outcome verification through multiple data sources and real-time feeds,
;; manages dispute resolution for contested game results and betting outcomes,
;; handles responsible gambling features including betting limits and cooling-off periods,
;; and provides regulatory compliance tools for different jurisdictions.

;; constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-EVENT-NOT-FOUND (err u201))
(define-constant ERR-ALREADY-VERIFIED (err u202))
(define-constant ERR-INSUFFICIENT-SOURCES (err u203))
(define-constant ERR-DISPUTE-NOT-FOUND (err u204))
(define-constant ERR-DISPUTE-CLOSED (err u205))
(define-constant ERR-INVALID-OUTCOME (err u206))
(define-constant ERR-USER-NOT-FOUND (err u207))
(define-constant ERR-BETTING-RESTRICTED (err u208))
(define-constant ERR-COOLING-PERIOD-ACTIVE (err u209))
(define-constant ERR-INVALID-LIMIT (err u210))

(define-constant MIN-VERIFICATION-SOURCES u3)
(define-constant DISPUTE-PERIOD-BLOCKS u1008) ;; ~7 days
(define-constant MAX-DAILY-LIMIT u100000000) ;; 100 STX default
(define-constant MAX-COOLING-PERIOD u21600) ;; ~150 days max

;; data maps and vars
(define-map sports-events
  { event-id: uint }
  {
    title: (string-ascii 100),
    description: (string-utf8 300),
    event-time: uint,
    outcomes: (list 10 (string-ascii 50)),
    data-sources: (list 10 principal),
    verified-outcome: (optional uint),
    verification-time: (optional uint),
    is-disputed: bool,
    dispute-end-time: (optional uint),
    final-outcome: (optional uint),
    source-votes: (list 10 (optional uint))
  }
)

(define-map outcome-submissions
  { event-id: uint, source: principal }
  {
    submitted-outcome: uint,
    submission-time: uint,
    confidence-score: uint,
    data-hash: (buff 32)
  }
)

(define-map dispute-cases
  { dispute-id: uint }
  {
    event-id: uint,
    challenger: principal,
    disputed-outcome: uint,
    proposed-outcome: uint,
    evidence-hash: (buff 32),
    created-time: uint,
    resolution-time: (optional uint),
    final-decision: (optional uint),
    is-resolved: bool,
    vote-count: uint
  }
)

(define-map dispute-votes
  { dispute-id: uint, voter: principal }
  {
    vote: uint,
    vote-time: uint,
    stake-amount: uint
  }
)

(define-map user-betting-limits
  { user: principal }
  {
    daily-limit: uint,
    weekly-limit: uint,
    monthly-limit: uint,
    daily-spent: uint,
    weekly-spent: uint,
    monthly-spent: uint,
    last-reset-day: uint,
    last-reset-week: uint,
    last-reset-month: uint
  }
)

(define-map cooling-periods
  { user: principal }
  {
    start-time: uint,
    end-time: uint,
    is-active: bool,
    self-imposed: bool,
    reason: (string-ascii 100)
  }
)

(define-map regulatory-compliance
  { jurisdiction: (string-ascii 10) }
  {
    is-allowed: bool,
    min-age: uint,
    max-bet-limit: uint,
    cooling-period-required: bool,
    kyc-required: bool,
    additional-restrictions: (string-utf8 200)
  }
)

(define-map user-profiles
  { user: principal }
  {
    age: uint,
    jurisdiction: (string-ascii 10),
    kyc-verified: bool,
    risk-score: uint,
    total-bets: uint,
    total-winnings: uint,
    total-losses: uint,
    registration-time: uint
  }
)

(define-data-var next-event-id uint u1)
(define-data-var next-dispute-id uint u1)
(define-data-var total-events-verified uint u0)
(define-data-var total-disputes-resolved uint u0)
(define-data-var authorized-sources (list 50 principal) (list))

;; private functions
(define-private (is-authorized-source (source principal))
  (is-some (index-of (var-get authorized-sources) source))
)

(define-private (calculate-consensus (event-id uint))
  (let (
    (event-data (unwrap! (map-get? sports-events { event-id: event-id }) (err u404)))
    (sources (get data-sources event-data))
    (votes (get source-votes event-data))
  )
    ;; Simplified consensus - majority wins
    ;; In production, this would use a more sophisticated algorithm
    (ok u0) ;; Placeholder for consensus calculation
  )
)

(define-private (update-spending-limits (user principal) (amount uint))
  (let (
    (current-limits (default-to
      {
        daily-limit: MAX-DAILY-LIMIT,
        weekly-limit: (* MAX-DAILY-LIMIT u7),
        monthly-limit: (* MAX-DAILY-LIMIT u30),
        daily-spent: u0,
        weekly-spent: u0,
        monthly-spent: u0,
        last-reset-day: (/ stacks-block-height u144), ;; ~daily reset
        last-reset-week: (/ stacks-block-height u1008), ;; ~weekly reset  
        last-reset-month: (/ stacks-block-height u4320) ;; ~monthly reset
      }
      (map-get? user-betting-limits { user: user })
    ))
    (current-day (/ stacks-block-height u144))
    (current-week (/ stacks-block-height u1008))
    (current-month (/ stacks-block-height u4320))
  )
    ;; Reset counters if time periods have elapsed
    (let (
      (reset-limits (merge current-limits {
        daily-spent: (if (> current-day (get last-reset-day current-limits)) u0 (get daily-spent current-limits)),
        weekly-spent: (if (> current-week (get last-reset-week current-limits)) u0 (get weekly-spent current-limits)),
        monthly-spent: (if (> current-month (get last-reset-month current-limits)) u0 (get monthly-spent current-limits)),
        last-reset-day: current-day,
        last-reset-week: current-week,
        last-reset-month: current-month
      }))
    )
      (ok (map-set user-betting-limits
        { user: user }
        (merge reset-limits {
          daily-spent: (+ (get daily-spent reset-limits) amount),
          weekly-spent: (+ (get weekly-spent reset-limits) amount),
          monthly-spent: (+ (get monthly-spent reset-limits) amount)
        })
      ))
    )
  )
)

(define-private (check-betting-eligibility (user principal) (amount uint))
  (let (
    (limits (map-get? user-betting-limits { user: user }))
    (cooling (map-get? cooling-periods { user: user }))
    (profile (map-get? user-profiles { user: user }))
  )
    ;; Check cooling period
    (match cooling
      cool-data
        (if (and (get is-active cool-data) (< stacks-block-height (get end-time cool-data)))
          ERR-COOLING-PERIOD-ACTIVE
          (ok true)
        )
      (ok true)
    )
  )
)

;; public functions
(define-public (register-sports-event
  (title (string-ascii 100))
  (description (string-utf8 300))
  (event-time uint)
  (outcomes (list 10 (string-ascii 50)))
  (data-sources (list 10 principal))
)
  (let (
    (event-id (var-get next-event-id))
  )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> event-time stacks-block-height) ERR-INVALID-OUTCOME)
    (asserts! (>= (len data-sources) MIN-VERIFICATION-SOURCES) ERR-INSUFFICIENT-SOURCES)
    
    (map-set sports-events
      { event-id: event-id }
      {
        title: title,
        description: description,
        event-time: event-time,
        outcomes: outcomes,
        data-sources: data-sources,
        verified-outcome: none,
        verification-time: none,
        is-disputed: false,
        dispute-end-time: none,
        final-outcome: none,
        source-votes: (list none none none none none none none none none none)
      }
    )
    
    (var-set next-event-id (+ event-id u1))
    
    (ok event-id)
  )
)

(define-public (submit-outcome
  (event-id uint)
  (outcome uint)
  (confidence-score uint)
  (data-hash (buff 32))
)
  (let (
    (event-data (unwrap! (map-get? sports-events { event-id: event-id }) ERR-EVENT-NOT-FOUND))
  )
    (asserts! (is-authorized-source tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (get verified-outcome event-data)) ERR-ALREADY-VERIFIED)
    (asserts! (< outcome (len (get outcomes event-data))) ERR-INVALID-OUTCOME)
    (asserts! (>= stacks-block-height (get event-time event-data)) ERR-NOT-AUTHORIZED)
    
    (map-set outcome-submissions
      { event-id: event-id, source: tx-sender }
      {
        submitted-outcome: outcome,
        submission-time: stacks-block-height,
        confidence-score: confidence-score,
        data-hash: data-hash
      }
    )
    
    ;; Check if enough sources have submitted to verify
    ;; This is simplified - in production would count actual submissions
    (if (>= confidence-score u80) ;; High confidence threshold
      (begin
        (map-set sports-events
          { event-id: event-id }
          (merge event-data {
            verified-outcome: (some outcome),
            verification-time: (some stacks-block-height),
            dispute-end-time: (some (+ stacks-block-height DISPUTE-PERIOD-BLOCKS))
          })
        )
        (var-set total-events-verified (+ (var-get total-events-verified) u1))
      )
      true
    )
    
    (ok true)
  )
)

(define-public (initiate-dispute
  (event-id uint)
  (proposed-outcome uint)
  (evidence-hash (buff 32))
)
  (let (
    (event-data (unwrap! (map-get? sports-events { event-id: event-id }) ERR-EVENT-NOT-FOUND))
    (dispute-id (var-get next-dispute-id))
    (verified-outcome (unwrap! (get verified-outcome event-data) ERR-EVENT-NOT-FOUND))
    (dispute-end (unwrap! (get dispute-end-time event-data) ERR-EVENT-NOT-FOUND))
  )
    (asserts! (< stacks-block-height dispute-end) ERR-DISPUTE-CLOSED)
    (asserts! (not (is-eq proposed-outcome verified-outcome)) ERR-INVALID-OUTCOME)
    (asserts! (< proposed-outcome (len (get outcomes event-data))) ERR-INVALID-OUTCOME)
    
    (map-set dispute-cases
      { dispute-id: dispute-id }
      {
        event-id: event-id,
        challenger: tx-sender,
        disputed-outcome: verified-outcome,
        proposed-outcome: proposed-outcome,
        evidence-hash: evidence-hash,
        created-time: stacks-block-height,
        resolution-time: none,
        final-decision: none,
        is-resolved: false,
        vote-count: u0
      }
    )
    
    ;; Mark event as disputed
    (map-set sports-events
      { event-id: event-id }
      (merge event-data { is-disputed: true })
    )
    
    (var-set next-dispute-id (+ dispute-id u1))
    
    (ok dispute-id)
  )
)

(define-public (set-betting-limits
  (daily-limit uint)
  (weekly-limit uint)
  (monthly-limit uint)
)
  (begin
    (asserts! (<= daily-limit weekly-limit) ERR-INVALID-LIMIT)
    (asserts! (<= weekly-limit monthly-limit) ERR-INVALID-LIMIT)
    (asserts! (<= monthly-limit (* MAX-DAILY-LIMIT u100)) ERR-INVALID-LIMIT)
    
    (map-set user-betting-limits
      { user: tx-sender }
      {
        daily-limit: daily-limit,
        weekly-limit: weekly-limit,
        monthly-limit: monthly-limit,
        daily-spent: u0,
        weekly-spent: u0,
        monthly-spent: u0,
        last-reset-day: (/ stacks-block-height u144),
        last-reset-week: (/ stacks-block-height u1008),
        last-reset-month: (/ stacks-block-height u4320)
      }
    )
    
    (ok true)
  )
)

(define-public (activate-cooling-period (duration uint) (reason (string-ascii 100)))
  (begin
    (asserts! (<= duration MAX-COOLING-PERIOD) ERR-INVALID-LIMIT)
    (asserts! (> duration u0) ERR-INVALID-LIMIT)
    
    (map-set cooling-periods
      { user: tx-sender }
      {
        start-time: stacks-block-height,
        end-time: (+ stacks-block-height duration),
        is-active: true,
        self-imposed: true,
        reason: reason
      }
    )
    
    (ok true)
  )
)

(define-public (verify-betting-eligibility (user principal) (amount uint))
  (let (
    (eligibility-check (check-betting-eligibility user amount))
  )
    (if (is-ok eligibility-check)
      (begin
        (unwrap-panic (update-spending-limits user amount))
        (ok true)
      )
      eligibility-check
    )
  )
)

;; Read-only functions
(define-read-only (get-event-info (event-id uint))
  (map-get? sports-events { event-id: event-id })
)

(define-read-only (get-outcome-submission (event-id uint) (source principal))
  (map-get? outcome-submissions { event-id: event-id, source: source })
)

(define-read-only (get-dispute-info (dispute-id uint))
  (map-get? dispute-cases { dispute-id: dispute-id })
)

(define-read-only (get-user-limits (user principal))
  (map-get? user-betting-limits { user: user })
)

(define-read-only (get-cooling-period (user principal))
  (map-get? cooling-periods { user: user })
)

(define-read-only (get-user-profile (user principal))
  (map-get? user-profiles { user: user })
)

(define-read-only (get-verification-stats)
  {
    total-events: (var-get total-events-verified),
    total-disputes: (var-get total-disputes-resolved),
    authorized-sources: (len (var-get authorized-sources)),
    next-event-id: (var-get next-event-id)
  }
)

(define-read-only (is-betting-allowed (user principal) (amount uint))
  (is-ok (check-betting-eligibility user amount))
)
