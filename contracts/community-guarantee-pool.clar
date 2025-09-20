;; Community Guarantee Pool Contract
;; Risk pooling and community-backed guarantees

;; Constants
(define-constant ERR_UNAUTHORIZED (err u3001))
(define-constant ERR_GUARANTEE_NOT_FOUND (err u3002))
(define-constant ERR_INSUFFICIENT_FUNDS (err u3003))
(define-constant ERR_INVALID_AMOUNT (err u3004))
(define-constant ERR_POOL_NOT_FOUND (err u3005))
(define-constant ERR_INSUFFICIENT_STAKE (err u3006))

(define-constant MIN_GUARANTEE_AMOUNT u1000000)
(define-constant MIN_GUARANTOR_STAKE u50000000)
(define-constant GUARANTEE_VALIDITY_PERIOD u14400)

(define-constant GUARANTEE_STATUS_ACTIVE u0)
(define-constant GUARANTEE_STATUS_FULFILLED u1)
(define-constant GUARANTEE_STATUS_CLAIMED u2)

(define-constant POOL_STATUS_ACTIVE u0)
(define-constant POOL_STATUS_CLOSED u1)

;; Data Maps
(define-map guarantee-pools
  { pool-id: uint }
  {
    name: (string-ascii 128),
    creator: principal,
    total-pool-amount: uint,
    available-amount: uint,
    active-guarantees: uint,
    creation-block: uint,
    status: uint,
    min-credit-score: uint
  }
)

(define-map loan-guarantees
  { loan-id: uint, pool-id: uint }
  {
    guaranteed-amount: uint,
    guarantors-count: uint,
    guarantee-block: uint,
    expiry-block: uint,
    status: uint
  }
)

(define-map pool-memberships
  { pool-id: uint, member: principal }
  {
    stake-amount: uint,
    join-block: uint,
    is-active: bool
  }
)

(define-map individual-guarantees
  { guarantor: principal, loan-id: uint, pool-id: uint }
  {
    guarantee-amount: uint,
    guarantee-block: uint,
    status: uint
  }
)

(define-data-var pool-counter uint u0)
(define-data-var total-pool-value uint u0)
(define-data-var total-guarantees-active uint u0)

;; Private Functions
(define-private (is-loan-eligible (credit-score uint) (pool-id uint))
  (match (map-get? guarantee-pools { pool-id: pool-id })
    pool (and 
      (is-eq (get status pool) POOL_STATUS_ACTIVE)
      (>= credit-score (get min-credit-score pool))
    )
    false
  )
)

;; Public Functions
(define-public (create-guarantee-pool (name (string-ascii 128)) (initial-stake uint) (min-credit-score uint))
  (let ((creator tx-sender)
        (pool-id (+ (var-get pool-counter) u1)))
    (asserts! (>= initial-stake MIN_GUARANTOR_STAKE) ERR_INSUFFICIENT_STAKE)
    (try! (stx-transfer? initial-stake creator (as-contract tx-sender)))
    
    (map-set guarantee-pools
      { pool-id: pool-id }
      {
        name: name,
        creator: creator,
        total-pool-amount: initial-stake,
        available-amount: initial-stake,
        active-guarantees: u0,
        creation-block: block-height,
        status: POOL_STATUS_ACTIVE,
        min-credit-score: min-credit-score
      }
    )
    
    (map-set pool-memberships
      { pool-id: pool-id, member: creator }
      {
        stake-amount: initial-stake,
        join-block: block-height,
        is-active: true
      }
    )
    
    (var-set pool-counter pool-id)
    (var-set total-pool-value (+ (var-get total-pool-value) initial-stake))
    (ok pool-id)
  )
)

(define-public (join-guarantee-pool (pool-id uint) (stake-amount uint))
  (let ((member tx-sender))
    (match (map-get? guarantee-pools { pool-id: pool-id })
      pool (begin
        (asserts! (>= stake-amount MIN_GUARANTOR_STAKE) ERR_INSUFFICIENT_STAKE)
        (asserts! (is-eq (get status pool) POOL_STATUS_ACTIVE) ERR_UNAUTHORIZED)
        (try! (stx-transfer? stake-amount member (as-contract tx-sender)))
        
        (map-set pool-memberships
          { pool-id: pool-id, member: member }
          {
            stake-amount: stake-amount,
            join-block: block-height,
            is-active: true
          }
        )
        
        (map-set guarantee-pools
          { pool-id: pool-id }
          (merge pool {
            total-pool-amount: (+ (get total-pool-amount pool) stake-amount),
            available-amount: (+ (get available-amount pool) stake-amount)
          })
        )
        
        (var-set total-pool-value (+ (var-get total-pool-value) stake-amount))
        (ok true)
      )
      ERR_POOL_NOT_FOUND
    )
  )
)

(define-public (provide-loan-guarantee (loan-id uint) (pool-id uint) (guarantee-amount uint) (credit-score uint))
  (let ((guarantor tx-sender))
    (match (map-get? guarantee-pools { pool-id: pool-id })
      pool (match (map-get? pool-memberships { pool-id: pool-id, member: guarantor })
        membership (begin
          (asserts! (>= guarantee-amount MIN_GUARANTEE_AMOUNT) ERR_INVALID_AMOUNT)
          (asserts! (is-loan-eligible credit-score pool-id) ERR_UNAUTHORIZED)
          (asserts! (get is-active membership) ERR_UNAUTHORIZED)
          
          (map-set individual-guarantees
            { guarantor: guarantor, loan-id: loan-id, pool-id: pool-id }
            {
              guarantee-amount: guarantee-amount,
              guarantee-block: block-height,
              status: GUARANTEE_STATUS_ACTIVE
            }
          )
          
          (match (map-get? loan-guarantees { loan-id: loan-id, pool-id: pool-id })
            existing-guarantee (map-set loan-guarantees
              { loan-id: loan-id, pool-id: pool-id }
              (merge existing-guarantee {
                guaranteed-amount: (+ (get guaranteed-amount existing-guarantee) guarantee-amount),
                guarantors-count: (+ (get guarantors-count existing-guarantee) u1)
              })
            )
            (map-set loan-guarantees
              { loan-id: loan-id, pool-id: pool-id }
              {
                guaranteed-amount: guarantee-amount,
                guarantors-count: u1,
                guarantee-block: block-height,
                expiry-block: (+ block-height GUARANTEE_VALIDITY_PERIOD),
                status: GUARANTEE_STATUS_ACTIVE
              }
            )
          )
          
          (map-set guarantee-pools
            { pool-id: pool-id }
            (merge pool {
              available-amount: (- (get available-amount pool) guarantee-amount),
              active-guarantees: (+ (get active-guarantees pool) u1)
            })
          )
          
          (var-set total-guarantees-active (+ (var-get total-guarantees-active) u1))
          (ok true)
        )
        ERR_UNAUTHORIZED
      )
      ERR_POOL_NOT_FOUND
    )
  )
)

(define-public (claim-guarantee-payout (loan-id uint) (pool-id uint))
  (let ((claimer tx-sender))
    (match (map-get? loan-guarantees { loan-id: loan-id, pool-id: pool-id })
      loan-guarantee (begin
        (asserts! (is-eq (get status loan-guarantee) GUARANTEE_STATUS_ACTIVE) ERR_UNAUTHORIZED)
        (asserts! (<= block-height (get expiry-block loan-guarantee)) ERR_UNAUTHORIZED)
        
        (try! (as-contract (stx-transfer? (get guaranteed-amount loan-guarantee) tx-sender claimer)))
        
        (map-set loan-guarantees
          { loan-id: loan-id, pool-id: pool-id }
          (merge loan-guarantee { status: GUARANTEE_STATUS_CLAIMED })
        )
        
        (var-set total-guarantees-active (- (var-get total-guarantees-active) u1))
        (ok true)
      )
      ERR_GUARANTEE_NOT_FOUND
    )
  )
)

;; Read-only Functions
(define-read-only (get-guarantee-pool (pool-id uint))
  (map-get? guarantee-pools { pool-id: pool-id })
)

(define-read-only (get-loan-guarantee (loan-id uint) (pool-id uint))
  (map-get? loan-guarantees { loan-id: loan-id, pool-id: pool-id })
)

(define-read-only (get-pool-membership (pool-id uint) (member principal))
  (map-get? pool-memberships { pool-id: pool-id, member: member })
)

(define-read-only (get-platform-stats)
  {
    total-pools: (var-get pool-counter),
    total-pool-value: (var-get total-pool-value),
    active-guarantees: (var-get total-guarantees-active)
  }
)