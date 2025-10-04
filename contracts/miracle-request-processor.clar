;; Miracle Request Processor Contract
;; Processes and validates miracle requests through celestial approval chains

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-insufficient-faith (err u202))
(define-constant err-already-processed (err u203))
(define-constant err-invalid-request (err u204))
(define-constant err-approval-denied (err u205))
(define-constant err-max-requests-exceeded (err u206))

;; Approval thresholds
(define-constant min-faith-level u50)
(define-constant required-approvals u3)
(define-constant max-daily-requests u5)

;; Data Variables
(define-data-var miracle-id-counter uint u0)
(define-data-var total-processed uint u0)
(define-data-var successful-miracles uint u0)
(define-data-var active-approvers uint u0)

;; Data Maps
(define-map miracle-requests
  { id: uint }
  {
    requester: principal,
    faith-level: uint,
    request-type: (string-ascii 64),
    description: (string-ascii 256),
    timestamp: uint,
    approvals: uint,
    denials: uint,
    status: (string-ascii 32),
    outcome: (optional bool),
    urgency: uint,
    category: (string-ascii 32)
  }
)

(define-map celestial-approvers
  { approver: principal }
  {
    approval-power: uint,
    specialization: (string-ascii 64),
    active: bool,
    total-approvals: uint,
    total-denials: uint
  }
)

(define-map approval-votes
  { miracle-id: uint, approver: principal }
  {
    vote: bool,
    timestamp: uint,
    comments: (string-ascii 128)
  }
)

(define-map user-request-history
  { user: principal, date: uint }
  { requests-today: uint }
)

(define-map faith-authentication
  { user: principal }
  {
    faith-level: uint,
    verified: bool,
    last-miracle: uint,
    total-requests: uint,
    success-rate: uint
  }
)

;; Private Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (validate-faith-level (user principal) (required-level uint))
  (let ((faith-data (map-get? faith-authentication { user: user })))
    (match faith-data
      user-faith (>= (get faith-level user-faith) required-level)
      false
    )
  )
)

(define-private (check-daily-request-limit (user principal))
  (let (
    (today (/ stacks-block-height u144)) ;; Approximate daily blocks
    (history (map-get? user-request-history { user: user, date: today }))
  )
    (match history
      user-history (< (get requests-today user-history) max-daily-requests)
      true
    )
  )
)

(define-private (update-daily-requests (user principal))
  (let (
    (today (/ stacks-block-height u144))
    (current-history (map-get? user-request-history { user: user, date: today }))
  )
    (match current-history
      history (map-set user-request-history
        { user: user, date: today }
        { requests-today: (+ (get requests-today history) u1) })
      (map-set user-request-history
        { user: user, date: today }
        { requests-today: u1 })
    )
  )
)

(define-private (calculate-success-rate (user principal))
  (let ((faith-data (unwrap-panic (map-get? faith-authentication { user: user }))))
    (let (
      (total (get total-requests faith-data))
      (success (get success-rate faith-data))
    )
      (if (> total u0)
        (/ (* success u100) total)
        u0
      )
    )
  )
)

(define-private (has-sufficient-approvals (miracle-id uint))
  (let ((request (unwrap-panic (map-get? miracle-requests { id: miracle-id }))))
    (>= (get approvals request) required-approvals)
  )
)

;; Public Functions
(define-public (process-miracle-request (request-type (string-ascii 64)) (description (string-ascii 256)) (faith-level uint) (urgency uint) (category (string-ascii 32)))
  (let (
    (requester tx-sender)
    (new-id (+ (var-get miracle-id-counter) u1))
    (current-time stacks-block-height)
  )
    ;; Validate inputs
    (asserts! (>= faith-level min-faith-level) err-insufficient-faith)
    (asserts! (validate-faith-level requester min-faith-level) err-insufficient-faith)
    (asserts! (check-daily-request-limit requester) err-max-requests-exceeded)
    (asserts! (and (>= urgency u1) (<= urgency u10)) err-invalid-request)
    
    ;; Create miracle request
    (map-set miracle-requests
      { id: new-id }
      {
        requester: requester,
        faith-level: faith-level,
        request-type: request-type,
        description: description,
        timestamp: current-time,
        approvals: u0,
        denials: u0,
        status: "pending",
        outcome: none,
        urgency: urgency,
        category: category
      }
    )
    
    ;; Update user request history
    (update-daily-requests requester)
    
    ;; Update counter
    (var-set miracle-id-counter new-id)
    
    (ok new-id)
  )
)

(define-public (approve-miracle (miracle-id uint) (comments (string-ascii 128)))
  (let (
    (approver tx-sender)
    (request (unwrap! (map-get? miracle-requests { id: miracle-id }) err-not-found))
    (approver-data (unwrap! (map-get? celestial-approvers { approver: approver }) err-owner-only))
  )
    ;; Validate approver and request status
    (asserts! (get active approver-data) err-owner-only)
    (asserts! (is-eq (get status request) "pending") err-already-processed)
    
    ;; Record vote
    (map-set approval-votes
      { miracle-id: miracle-id, approver: approver }
      {
        vote: true,
        timestamp: stacks-block-height,
        comments: comments
      }
    )
    
    ;; Update request with approval
    (map-set miracle-requests
      { id: miracle-id }
      (merge request { approvals: (+ (get approvals request) u1) })
    )
    
    ;; Update approver stats
    (map-set celestial-approvers
      { approver: approver }
      (merge approver-data { total-approvals: (+ (get total-approvals approver-data) u1) })
    )
    
    ;; Check if sufficient approvals reached
    (if (has-sufficient-approvals miracle-id)
      (finalize-miracle miracle-id true)
      (ok true)
    )
  )
)

(define-public (deny-miracle (miracle-id uint) (comments (string-ascii 128)))
  (let (
    (approver tx-sender)
    (request (unwrap! (map-get? miracle-requests { id: miracle-id }) err-not-found))
    (approver-data (unwrap! (map-get? celestial-approvers { approver: approver }) err-owner-only))
  )
    ;; Validate approver and request status
    (asserts! (get active approver-data) err-owner-only)
    (asserts! (is-eq (get status request) "pending") err-already-processed)
    
    ;; Record vote
    (map-set approval-votes
      { miracle-id: miracle-id, approver: approver }
      {
        vote: false,
        timestamp: stacks-block-height,
        comments: comments
      }
    )
    
    ;; Update request with denial
    (map-set miracle-requests
      { id: miracle-id }
      (merge request { denials: (+ (get denials request) u1) })
    )
    
    ;; Update approver stats
    (map-set celestial-approvers
      { approver: approver }
      (merge approver-data { total-denials: (+ (get total-denials approver-data) u1) })
    )
    
    ;; Check if too many denials
    (if (>= (get denials request) required-approvals)
      (finalize-miracle miracle-id false)
      (ok true)
    )
  )
)

(define-public (finalize-miracle (miracle-id uint) (approved bool))
  (let ((request (unwrap! (map-get? miracle-requests { id: miracle-id }) err-not-found)))
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (is-eq (get status request) "pending") err-already-processed)
    
    ;; Update miracle status
    (map-set miracle-requests
      { id: miracle-id }
      (merge request {
        status: (if approved "approved" "denied"),
        outcome: (some approved)
      })
    )
    
    ;; Update global counters
    (var-set total-processed (+ (var-get total-processed) u1))
    (if approved
      (var-set successful-miracles (+ (var-get successful-miracles) u1))
      true
    )
    
    (ok approved)
  )
)

(define-public (register-celestial-approver (approver principal) (approval-power uint) (specialization (string-ascii 64)))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    
    (map-set celestial-approvers
      { approver: approver }
      {
        approval-power: approval-power,
        specialization: specialization,
        active: true,
        total-approvals: u0,
        total-denials: u0
      }
    )
    
    (var-set active-approvers (+ (var-get active-approvers) u1))
    (ok true)
  )
)

(define-public (authenticate-faith (user principal) (faith-level uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (<= faith-level u100) err-invalid-request)
    
    (map-set faith-authentication
      { user: user }
      {
        faith-level: faith-level,
        verified: true,
        last-miracle: u0,
        total-requests: u0,
        success-rate: u0
      }
    )
    
    (ok true)
  )
)

;; Read-Only Functions
(define-read-only (get-miracle-status (miracle-id uint))
  (map-get? miracle-requests { id: miracle-id })
)

(define-read-only (get-faith-level (user principal))
  (default-to u0 (get faith-level (map-get? faith-authentication { user: user })))
)

(define-read-only (get-approver-info (approver principal))
  (map-get? celestial-approvers { approver: approver })
)

(define-read-only (get-approval-vote (miracle-id uint) (approver principal))
  (map-get? approval-votes { miracle-id: miracle-id, approver: approver })
)

(define-read-only (get-system-stats)
  {
    total-processed: (var-get total-processed),
    successful-miracles: (var-get successful-miracles),
    active-approvers: (var-get active-approvers),
    next-miracle-id: (+ (var-get miracle-id-counter) u1),
    success-rate: (if (> (var-get total-processed) u0)
                    (/ (* (var-get successful-miracles) u100) (var-get total-processed))
                    u0)
  }
)

(define-read-only (get-user-faith-info (user principal))
  (map-get? faith-authentication { user: user })
)

(define-read-only (get-daily-request-count (user principal))
  (let ((today (/ stacks-block-height u144)))
    (default-to u0 (get requests-today (map-get? user-request-history { user: user, date: today })))
  )
)

;; Administrative Functions
(define-public (deactivate-approver (approver principal))
  (let ((approver-data (unwrap! (map-get? celestial-approvers { approver: approver }) err-not-found)))
    (asserts! (is-contract-owner) err-owner-only)
    
    (map-set celestial-approvers
      { approver: approver }
      (merge approver-data { active: false })
    )
    
    (var-set active-approvers (- (var-get active-approvers) u1))
    (ok true)
  )
)


