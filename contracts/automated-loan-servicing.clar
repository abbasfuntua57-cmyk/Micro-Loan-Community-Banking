;; Automated Loan Servicing Contract
;; End-to-end loan lifecycle management with automated origination

;; Constants
(define-constant ERR_LOAN_NOT_FOUND (err u2001))
(define-constant ERR_UNAUTHORIZED (err u2002))
(define-constant ERR_INVALID_TERMS (err u2003))
(define-constant ERR_LOAN_NOT_ACTIVE (err u2004))
(define-constant ERR_INVALID_AMOUNT (err u2005))

(define-constant MIN_LOAN_AMOUNT u10000000)
(define-constant MAX_LOAN_AMOUNT u100000000000)
(define-constant MIN_LOAN_TERM u144)
(define-constant MAX_LOAN_TERM u14400)

(define-constant LOAN_STATUS_PENDING u0)
(define-constant LOAN_STATUS_ACTIVE u1)
(define-constant LOAN_STATUS_PAID u2)
(define-constant LOAN_STATUS_DEFAULTED u3)

;; Data Maps
(define-map loans
  { loan-id: uint }
  {
    borrower: principal,
    lender: principal,
    principal-amount: uint,
    interest-rate: uint,
    term-length: uint,
    origination-block: uint,
    due-block: uint,
    status: uint,
    total-amount-due: uint,
    amount-paid: uint,
    purpose: (string-ascii 256)
  }
)

(define-map loan-applications
  { application-id: uint }
  {
    borrower: principal,
    requested-amount: uint,
    requested-term: uint,
    interest-rate: uint,
    purpose: (string-ascii 256),
    application-block: uint,
    status: uint
  }
)

(define-data-var loan-counter uint u0)
(define-data-var application-counter uint u0)
(define-data-var total-volume uint u0)

;; Private Functions
(define-private (calculate-total-due (principal-amount uint) (interest-rate uint))
  (let ((interest-amount (/ (* principal-amount interest-rate) u10000)))
    (+ principal-amount interest-amount)
  )
)

(define-private (calculate-interest-rate (credit-score uint))
  (let ((base-rate u500))
    (if (< credit-score u500)
      (+ base-rate (- u500 credit-score))
      base-rate
    )
  )
)

;; Public Functions
(define-public (submit-loan-application (requested-amount uint) (requested-term uint) (purpose (string-ascii 256)) (credit-score uint))
  (let ((applicant tx-sender)
        (application-id (+ (var-get application-counter) u1))
        (calculated-rate (calculate-interest-rate credit-score)))
    (asserts! (>= requested-amount MIN_LOAN_AMOUNT) ERR_INVALID_TERMS)
    (asserts! (<= requested-amount MAX_LOAN_AMOUNT) ERR_INVALID_TERMS)
    (asserts! (>= requested-term MIN_LOAN_TERM) ERR_INVALID_TERMS)
    (asserts! (<= requested-term MAX_LOAN_TERM) ERR_INVALID_TERMS)
    
    (map-set loan-applications
      { application-id: application-id }
      {
        borrower: applicant,
        requested-amount: requested-amount,
        requested-term: requested-term,
        interest-rate: calculated-rate,
        purpose: purpose,
        application-block: block-height,
        status: LOAN_STATUS_PENDING
      }
    )
    
    (var-set application-counter application-id)
    (ok application-id)
  )
)

(define-public (fund-loan (application-id uint))
  (let ((lender tx-sender)
        (loan-id (+ (var-get loan-counter) u1)))
    (match (map-get? loan-applications { application-id: application-id })
      application (let ((total-due (calculate-total-due 
                         (get requested-amount application) 
                         (get interest-rate application))))
        (asserts! (is-eq (get status application) LOAN_STATUS_PENDING) ERR_LOAN_NOT_ACTIVE)
        (try! (stx-transfer? (get requested-amount application) lender (get borrower application)))
        
        (map-set loans
          { loan-id: loan-id }
          {
            borrower: (get borrower application),
            lender: lender,
            principal-amount: (get requested-amount application),
            interest-rate: (get interest-rate application),
            term-length: (get requested-term application),
            origination-block: block-height,
            due-block: (+ block-height (get requested-term application)),
            status: LOAN_STATUS_ACTIVE,
            total-amount-due: total-due,
            amount-paid: u0,
            purpose: (get purpose application)
          }
        )
        
        (map-set loan-applications
          { application-id: application-id }
          (merge application { status: LOAN_STATUS_ACTIVE })
        )
        
        (var-set loan-counter loan-id)
        (var-set total-volume (+ (var-get total-volume) (get requested-amount application)))
        (ok loan-id)
      )
      ERR_LOAN_NOT_FOUND
    )
  )
)

(define-public (make-payment (loan-id uint) (payment-amount uint))
  (let ((payer tx-sender))
    (match (map-get? loans { loan-id: loan-id })
      loan (let ((remaining-balance (- (get total-amount-due loan) (get amount-paid loan))))
        (asserts! (is-eq (get status loan) LOAN_STATUS_ACTIVE) ERR_LOAN_NOT_ACTIVE)
        (asserts! (is-eq payer (get borrower loan)) ERR_UNAUTHORIZED)
        (asserts! (> payment-amount u0) ERR_INVALID_AMOUNT)
        (asserts! (<= payment-amount remaining-balance) ERR_INVALID_AMOUNT)
        
        (try! (stx-transfer? payment-amount payer (get lender loan)))
        
        (let ((new-amount-paid (+ (get amount-paid loan) payment-amount))
              (is-fully-paid (>= new-amount-paid (get total-amount-due loan)))
              (new-status (if is-fully-paid LOAN_STATUS_PAID (get status loan))))
          (map-set loans
            { loan-id: loan-id }
            (merge loan {
              amount-paid: new-amount-paid,
              status: new-status
            })
          )
        )
        (ok true)
      )
      ERR_LOAN_NOT_FOUND
    )
  )
)

;; Read-only Functions
(define-read-only (get-loan (loan-id uint))
  (map-get? loans { loan-id: loan-id })
)

(define-read-only (get-application (application-id uint))
  (map-get? loan-applications { application-id: application-id })
)

(define-read-only (is-overdue (loan-id uint))
  (match (map-get? loans { loan-id: loan-id })
    loan (and (is-eq (get status loan) LOAN_STATUS_ACTIVE)
              (> block-height (get due-block loan)))
    false
  )
)

(define-read-only (get-platform-stats)
  {
    total-loans: (var-get loan-counter),
    total-applications: (var-get application-counter),
    total-volume: (var-get total-volume)
  }
)