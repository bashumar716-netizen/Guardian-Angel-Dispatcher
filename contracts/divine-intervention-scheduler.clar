;; Divine Intervention Scheduler Contract
;; Manages scheduling of divine interventions based on free will constraints

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-urgency (err u102))
(define-constant err-already-assigned (err u103))
(define-constant err-insufficient-faith (err u104))
(define-constant err-queue-full (err u105))

;; Data Variables
(define-data-var intervention-id-counter uint u0)
(define-data-var total-interventions uint u0)
(define-data-var active-angels uint u0)
(define-data-var max-queue-size uint u1000)

;; Data Maps
(define-map interventions
  { id: uint }
  {
    requester: principal,
    urgency: uint,
    request-type: (string-ascii 64),
    timestamp: uint,
    assigned-angel: (optional principal),
    status: (string-ascii 32),
    faith-level: uint,
    free-will-validated: bool
  }
)

(define-map angel-assignments
  { angel: principal }
  {
    current-interventions: uint,
    max-capacity: uint,
    specialization: (string-ascii 64),
    active: bool
  }
)

(define-map intervention-queue
  { position: uint }
  { intervention-id: uint }
)

(define-map user-faith-levels
  { user: principal }
  { faith-level: uint, last-updated: uint }
)

;; Private Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (validate-urgency (urgency uint))
  (and (>= urgency u1) (<= urgency u10))
)

(define-private (validate-free-will (requester principal) (intervention-type (string-ascii 64)))
  ;; Simplified free will validation - ensures user has minimum faith level
  (let ((faith-data (map-get? user-faith-levels { user: requester })))
    (match faith-data
      faith-info (>= (get faith-level faith-info) u25)
      false
    )
  )
)

(define-private (find-available-angel (intervention-type (string-ascii 64)))
  ;; Returns the best available angel for the intervention type
  ;; For now, returns contract owner as default angel
  (some contract-owner)
)

(define-private (add-to-queue (intervention-id uint))
  (let ((current-total (var-get total-interventions)))
    (if (< current-total (var-get max-queue-size))
      (begin
        (map-set intervention-queue 
          { position: current-total }
          { intervention-id: intervention-id })
        (var-set total-interventions (+ current-total u1))
        true
      )
      false
    )
  )
)

;; Public Functions
(define-public (submit-intervention-request (request-type (string-ascii 64)) (urgency uint))
  (let (
    (requester tx-sender)
    (new-id (+ (var-get intervention-id-counter) u1))
    (current-time stacks-block-height)
  )
    (asserts! (validate-urgency urgency) err-invalid-urgency)
    (asserts! (validate-free-will requester request-type) err-insufficient-faith)
    
    ;; Create intervention record
    (map-set interventions
      { id: new-id }
      {
        requester: requester,
        urgency: urgency,
        request-type: request-type,
        timestamp: current-time,
        assigned-angel: none,
        status: "pending",
        faith-level: (default-to u0 (get faith-level (map-get? user-faith-levels { user: requester }))),
        free-will-validated: true
      }
    )
    
    ;; Add to queue
    (asserts! (add-to-queue new-id) err-queue-full)
    
    ;; Update counter
    (var-set intervention-id-counter new-id)
    
    (ok new-id)
  )
)

(define-public (schedule-intervention (intervention-id uint))
  (let (
    (intervention (unwrap! (map-get? interventions { id: intervention-id }) err-not-found))
    (available-angel (find-available-angel (get request-type intervention)))
  )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (is-eq (get status intervention) "pending") err-already-assigned)
    
    ;; Assign angel and update status
    (map-set interventions
      { id: intervention-id }
      (merge intervention {
        assigned-angel: available-angel,
        status: "scheduled"
      })
    )
    
    (ok true)
  )
)

(define-public (complete-intervention (intervention-id uint) (successful bool))
  (let (
    (intervention (unwrap! (map-get? interventions { id: intervention-id }) err-not-found))
  )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (is-eq (get status intervention) "scheduled") err-not-found)
    
    ;; Update status
    (map-set interventions
      { id: intervention-id }
      (merge intervention {
        status: (if successful "completed" "failed")
      })
    )
    
    (ok successful)
  )
)

(define-public (register-angel (angel principal) (max-capacity uint) (specialization (string-ascii 64)))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    
    (map-set angel-assignments
      { angel: angel }
      {
        current-interventions: u0,
        max-capacity: max-capacity,
        specialization: specialization,
        active: true
      }
    )
    
    (var-set active-angels (+ (var-get active-angels) u1))
    (ok true)
  )
)

(define-public (update-faith-level (user principal) (new-faith-level uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (<= new-faith-level u100) err-invalid-urgency)
    
    (map-set user-faith-levels
      { user: user }
      {
        faith-level: new-faith-level,
        last-updated: stacks-block-height
      }
    )
    
    (ok true)
  )
)

;; Read-Only Functions
(define-read-only (get-intervention-details (intervention-id uint))
  (map-get? interventions { id: intervention-id })
)

(define-read-only (get-angel-availability (angel principal))
  (map-get? angel-assignments { angel: angel })
)

(define-read-only (get-faith-level (user principal))
  (default-to u0 (get faith-level (map-get? user-faith-levels { user: user })))
)

(define-read-only (get-queue-status)
  {
    total-interventions: (var-get total-interventions),
    active-angels: (var-get active-angels),
    max-queue-size: (var-get max-queue-size),
    next-id: (+ (var-get intervention-id-counter) u1)
  }
)

(define-read-only (get-intervention-by-position (position uint))
  (let (
    (queue-entry (map-get? intervention-queue { position: position }))
  )
    (match queue-entry
      entry (get-intervention-details (get intervention-id entry))
      none
    )
  )
)

;; Administrative Functions
(define-public (set-max-queue-size (new-size uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (var-set max-queue-size new-size)
    (ok true)
  )
)

