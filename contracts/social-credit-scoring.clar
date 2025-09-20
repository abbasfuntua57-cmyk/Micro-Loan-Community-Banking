;; Social Credit Scoring Contract
;; Community-based credit assessment using social attestations

;; Constants
(define-constant ERR_USER_NOT_FOUND (err u1001))
(define-constant ERR_INSUFFICIENT_STAKE (err u1002))
(define-constant ERR_UNAUTHORIZED (err u1003))
(define-constant MIN_STAKE u100000000)

;; Data Maps
(define-map user-profiles
  { user: principal }
  {
    credit-score: uint,
    reputation-stake: uint,
    total-attestations: uint,
    positive-attestations: uint,
    is-active: bool
  }
)

(define-map attestations
  { attestor: principal, attestee: principal }
  {
    score: uint,
    comment: (string-ascii 256),
    is-positive: bool
  }
)

(define-data-var total-users uint u0)

;; Private Functions
(define-private (calculate-score (user principal))
  (match (map-get? user-profiles { user: user })
    profile (if (> (get total-attestations profile) u0)
      (/ (* (get positive-attestations profile) u1000) (get total-attestations profile))
      u500)
    u0
  )
)

;; Public Functions
(define-public (register-user (initial-stake uint))
  (let ((user tx-sender))
    (asserts! (>= initial-stake MIN_STAKE) ERR_INSUFFICIENT_STAKE)
    (try! (stx-transfer? initial-stake user (as-contract tx-sender)))
    (map-set user-profiles
      { user: user }
      {
        credit-score: u500,
        reputation-stake: initial-stake,
        total-attestations: u0,
        positive-attestations: u0,
        is-active: true
      }
    )
    (var-set total-users (+ (var-get total-users) u1))
    (ok true)
  )
)

(define-public (provide-attestation (attestee principal) (score uint) (comment (string-ascii 256)) (is-positive bool))
  (let ((attestor tx-sender))
    (asserts! (is-some (map-get? user-profiles { user: attestee })) ERR_USER_NOT_FOUND)
    (map-set attestations
      { attestor: attestor, attestee: attestee }
      { score: score, comment: comment, is-positive: is-positive }
    )
    (match (map-get? user-profiles { user: attestee })
      profile (map-set user-profiles
        { user: attestee }
        (merge profile {
          total-attestations: (+ (get total-attestations profile) u1),
          positive-attestations: (if is-positive 
            (+ (get positive-attestations profile) u1)
            (get positive-attestations profile)
          ),
          credit-score: (calculate-score attestee)
        })
      )
      false
    )
    (ok true)
  )
)

;; Read-only Functions
(define-read-only (get-user-profile (user principal))
  (map-get? user-profiles { user: user })
)

(define-read-only (get-credit-score (user principal))
  (match (map-get? user-profiles { user: user })
    profile (some (get credit-score profile))
    none
  )
)

(define-read-only (get-total-users)
  (var-get total-users)
)