;; title: load-chart-verifier
;; version: 1.0.0
;; summary: Construction safety platform for verifying load calculations and ensuring chart compliance
;; description: Verify load calculations, ensure capacity compliance, review lift plans, prevent overloading, and ensure crane safety

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_CRANE_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_REGISTERED (err u102))
(define-constant ERR_INVALID_LOAD (err u103))
(define-constant ERR_OVERLOAD (err u104))
(define-constant ERR_LIFT_NOT_FOUND (err u105))
(define-constant ERR_INVALID_RADIUS (err u106))
(define-constant ERR_NOT_APPROVED (err u107))
(define-constant ERR_ALREADY_EXECUTED (err u108))

;; Lift status constants
(define-constant STATUS_PENDING u0)
(define-constant STATUS_APPROVED u1)
(define-constant STATUS_REJECTED u2)
(define-constant STATUS_EXECUTED u3)
(define-constant STATUS_CANCELLED u4)

;; Safety factor (percentage - 85% means 85% of rated capacity)
(define-constant SAFETY_FACTOR u85)
(define-constant PERCENTAGE_BASE u100)

;; data vars
(define-data-var crane-counter uint u0)
(define-data-var lift-counter uint u0)
(define-data-var violation-counter uint u0)

;; data maps

;; Operator and safety manager authorization
(define-map authorized-operators principal bool)
(define-map authorized-safety-managers principal bool)

;; Crane registry
(define-map cranes
  { crane-id: uint }
  {
    crane-identifier: (string-ascii 50),
    manufacturer: (string-ascii 100),
    model: (string-ascii 100),
    max-capacity: uint,  ;; in pounds
    max-radius: uint,    ;; in feet
    min-radius: uint,    ;; in feet
    certification-date: uint,
    is-active: bool,
    registered-by: principal
  }
)

;; Crane identifier to ID mapping
(define-map crane-identifier-to-id (string-ascii 50) uint)

;; Load chart entries (capacity at different radii)
(define-map load-chart-entries
  { crane-id: uint, radius: uint }
  { capacity: uint }  ;; Maximum load capacity at this radius in pounds
)

;; Lift plans
(define-map lift-plans
  { lift-id: uint }
  {
    crane-id: uint,
    operator: principal,
    planned-load: uint,      ;; in pounds
    planned-radius: uint,    ;; in feet
    lift-description: (string-ascii 500),
    submission-date: uint,
    status: uint,
    approved-by: (optional principal),
    approval-date: (optional uint),
    rejection-reason: (optional (string-ascii 500)),
    execution-date: (optional uint)
  }
)

;; Crane lift history
(define-map crane-lifts
  { crane-id: uint, index: uint }
  { lift-id: uint }
)

(define-map crane-lift-count
  { crane-id: uint }
  { count: uint }
)

;; Compliance violations
(define-map violations
  { violation-id: uint }
  {
    lift-id: uint,
    crane-id: uint,
    violation-type: (string-ascii 100),
    severity: uint,
    description: (string-ascii 500),
    reported-by: principal,
    report-date: uint
  }
)

;; Safety incidents
(define-map incidents
  { lift-id: uint }
  {
    incident-type: (string-ascii 100),
    severity: uint,
    injuries: bool,
    damage: bool,
    description: (string-ascii 500),
    reported-by: principal,
    report-date: uint
  }
)

;; public functions

;; Initialize contract owner as authorized
(begin
  (map-set authorized-operators CONTRACT_OWNER true)
  (map-set authorized-safety-managers CONTRACT_OWNER true)
)

;; Authorize an operator
(define-public (authorize-operator (operator principal))
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT_OWNER) (is-authorized-safety-manager tx-sender)) ERR_UNAUTHORIZED)
    (ok (map-set authorized-operators operator true))
  )
)

;; Revoke operator authorization
(define-public (revoke-operator (operator principal))
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT_OWNER) (is-authorized-safety-manager tx-sender)) ERR_UNAUTHORIZED)
    (ok (map-set authorized-operators operator false))
  )
)

;; Authorize a safety manager
(define-public (authorize-safety-manager (manager principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (ok (map-set authorized-safety-managers manager true))
  )
)

;; Register a new crane
(define-public (register-crane
    (crane-identifier (string-ascii 50))
    (manufacturer (string-ascii 100))
    (model (string-ascii 100))
    (max-capacity uint)
    (max-radius uint)
    (min-radius uint)
  )
  (let
    (
      (new-crane-id (+ (var-get crane-counter) u1))
      (existing-id (map-get? crane-identifier-to-id crane-identifier))
    )
    (asserts! (is-authorized-safety-manager tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-none existing-id) ERR_ALREADY_REGISTERED)
    (asserts! (> max-capacity u0) ERR_INVALID_LOAD)
    (asserts! (> max-radius min-radius) ERR_INVALID_RADIUS)
    
    (map-set cranes
      { crane-id: new-crane-id }
      {
        crane-identifier: crane-identifier,
        manufacturer: manufacturer,
        model: model,
        max-capacity: max-capacity,
        max-radius: max-radius,
        min-radius: min-radius,
        certification-date: block-height,
        is-active: true,
        registered-by: tx-sender
      }
    )
    
    (map-set crane-identifier-to-id crane-identifier new-crane-id)
    (map-set crane-lift-count { crane-id: new-crane-id } { count: u0 })
    (var-set crane-counter new-crane-id)
    (ok new-crane-id)
  )
)

;; Add load chart entry for a crane at specific radius
(define-public (add-load-chart-entry (crane-id uint) (radius uint) (capacity uint))
  (let
    (
      (crane (map-get? cranes { crane-id: crane-id }))
    )
    (asserts! (is-authorized-safety-manager tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-some crane) ERR_CRANE_NOT_FOUND)
    (asserts! (> capacity u0) ERR_INVALID_LOAD)
    
    (map-set load-chart-entries
      { crane-id: crane-id, radius: radius }
      { capacity: capacity }
    )
    (ok true)
  )
)

;; Submit a lift plan
(define-public (submit-lift-plan
    (crane-id uint)
    (planned-load uint)
    (planned-radius uint)
    (lift-description (string-ascii 500))
  )
  (let
    (
      (new-lift-id (+ (var-get lift-counter) u1))
      (crane (map-get? cranes { crane-id: crane-id }))
      (lift-count-data (default-to { count: u0 } (map-get? crane-lift-count { crane-id: crane-id })))
      (current-count (get count lift-count-data))
      (is-compliant (check-load-compliance-internal crane-id planned-load planned-radius))
    )
    (asserts! (is-authorized-operator tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-some crane) ERR_CRANE_NOT_FOUND)
    (asserts! (> planned-load u0) ERR_INVALID_LOAD)
    
    (map-set lift-plans
      { lift-id: new-lift-id }
      {
        crane-id: crane-id,
        operator: tx-sender,
        planned-load: planned-load,
        planned-radius: planned-radius,
        lift-description: lift-description,
        submission-date: block-height,
        status: (if is-compliant STATUS_PENDING STATUS_REJECTED),
        approved-by: none,
        approval-date: none,
        rejection-reason: (if is-compliant none (some "Load exceeds capacity at specified radius")),
        execution-date: none
      }
    )
    
    (map-set crane-lifts
      { crane-id: crane-id, index: current-count }
      { lift-id: new-lift-id }
    )
    
    (map-set crane-lift-count
      { crane-id: crane-id }
      { count: (+ current-count u1) }
    )
    
    (var-set lift-counter new-lift-id)
    (ok new-lift-id)
  )
)

;; Approve a lift plan
(define-public (approve-lift (lift-id uint))
  (let
    (
      (lift (map-get? lift-plans { lift-id: lift-id }))
    )
    (asserts! (is-authorized-safety-manager tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-some lift) ERR_LIFT_NOT_FOUND)
    
    (match lift lift-data
      (begin
        (asserts! (is-eq (get status lift-data) STATUS_PENDING) ERR_NOT_APPROVED)
        (map-set lift-plans
          { lift-id: lift-id }
          (merge lift-data {
            status: STATUS_APPROVED,
            approved-by: (some tx-sender),
            approval-date: (some block-height)
          })
        )
        (ok true)
      )
      ERR_LIFT_NOT_FOUND
    )
  )
)

;; Reject a lift plan
(define-public (reject-lift (lift-id uint) (reason (string-ascii 500)))
  (let
    (
      (lift (map-get? lift-plans { lift-id: lift-id }))
    )
    (asserts! (is-authorized-safety-manager tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-some lift) ERR_LIFT_NOT_FOUND)
    
    (match lift lift-data
      (begin
        (map-set lift-plans
          { lift-id: lift-id }
          (merge lift-data {
            status: STATUS_REJECTED,
            rejection-reason: (some reason)
          })
        )
        (ok true)
      )
      ERR_LIFT_NOT_FOUND
    )
  )
)

;; Record lift execution
(define-public (record-lift-execution (lift-id uint))
  (let
    (
      (lift (map-get? lift-plans { lift-id: lift-id }))
    )
    (asserts! (is-authorized-operator tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-some lift) ERR_LIFT_NOT_FOUND)
    
    (match lift lift-data
      (begin
        (asserts! (is-eq (get status lift-data) STATUS_APPROVED) ERR_NOT_APPROVED)
        (asserts! (is-eq (get operator lift-data) tx-sender) ERR_UNAUTHORIZED)
        (map-set lift-plans
          { lift-id: lift-id }
          (merge lift-data {
            status: STATUS_EXECUTED,
            execution-date: (some block-height)
          })
        )
        (ok true)
      )
      ERR_LIFT_NOT_FOUND
    )
  )
)

;; Report compliance violation
(define-public (report-violation
    (lift-id uint)
    (violation-type (string-ascii 100))
    (severity uint)
    (description (string-ascii 500))
  )
  (let
    (
      (new-violation-id (+ (var-get violation-counter) u1))
      (lift (map-get? lift-plans { lift-id: lift-id }))
    )
    (asserts! (is-authorized-safety-manager tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-some lift) ERR_LIFT_NOT_FOUND)
    
    (match lift lift-data
      (begin
        (map-set violations
          { violation-id: new-violation-id }
          {
            lift-id: lift-id,
            crane-id: (get crane-id lift-data),
            violation-type: violation-type,
            severity: severity,
            description: description,
            reported-by: tx-sender,
            report-date: block-height
          }
        )
        (var-set violation-counter new-violation-id)
        (ok new-violation-id)
      )
      ERR_LIFT_NOT_FOUND
    )
  )
)

;; Report safety incident
(define-public (report-incident
    (lift-id uint)
    (incident-type (string-ascii 100))
    (severity uint)
    (injuries bool)
    (damage bool)
    (description (string-ascii 500))
  )
  (let
    (
      (lift (map-get? lift-plans { lift-id: lift-id }))
    )
    (asserts! (or (is-authorized-operator tx-sender) (is-authorized-safety-manager tx-sender)) ERR_UNAUTHORIZED)
    (asserts! (is-some lift) ERR_LIFT_NOT_FOUND)
    
    (map-set incidents
      { lift-id: lift-id }
      {
        incident-type: incident-type,
        severity: severity,
        injuries: injuries,
        damage: damage,
        description: description,
        reported-by: tx-sender,
        report-date: block-height
      }
    )
    (ok true)
  )
)

;; Deactivate a crane
(define-public (deactivate-crane (crane-id uint))
  (let
    (
      (crane (map-get? cranes { crane-id: crane-id }))
    )
    (asserts! (is-authorized-safety-manager tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-some crane) ERR_CRANE_NOT_FOUND)
    
    (match crane crane-data
      (begin
        (map-set cranes
          { crane-id: crane-id }
          (merge crane-data { is-active: false })
        )
        (ok true)
      )
      ERR_CRANE_NOT_FOUND
    )
  )
)

;; read only functions

;; Check if operator is authorized
(define-read-only (is-authorized-operator (operator principal))
  (default-to false (map-get? authorized-operators operator))
)

;; Check if safety manager is authorized
(define-read-only (is-authorized-safety-manager (manager principal))
  (default-to false (map-get? authorized-safety-managers manager))
)

;; Get crane information
(define-read-only (get-crane (crane-id uint))
  (map-get? cranes { crane-id: crane-id })
)

;; Get crane ID from identifier
(define-read-only (get-crane-id (crane-identifier (string-ascii 50)))
  (map-get? crane-identifier-to-id crane-identifier)
)

;; Get load chart entry
(define-read-only (get-load-chart-entry (crane-id uint) (radius uint))
  (map-get? load-chart-entries { crane-id: crane-id, radius: radius })
)

;; Get lift plan
(define-read-only (get-lift-plan (lift-id uint))
  (map-get? lift-plans { lift-id: lift-id })
)

;; Get crane lift by index
(define-read-only (get-crane-lift-at-index (crane-id uint) (index uint))
  (map-get? crane-lifts { crane-id: crane-id, index: index })
)

;; Get crane lift count
(define-read-only (get-crane-lift-count (crane-id uint))
  (default-to { count: u0 } (map-get? crane-lift-count { crane-id: crane-id }))
)

;; Get violation
(define-read-only (get-violation (violation-id uint))
  (map-get? violations { violation-id: violation-id })
)

;; Get incident
(define-read-only (get-incident (lift-id uint))
  (map-get? incidents { lift-id: lift-id })
)

;; Check load compliance
(define-read-only (check-load-compliance (crane-id uint) (planned-load uint) (planned-radius uint))
  (ok (check-load-compliance-internal crane-id planned-load planned-radius))
)

;; Get capacity at radius
(define-read-only (get-capacity-at-radius (crane-id uint) (radius uint))
  (match (map-get? load-chart-entries { crane-id: crane-id, radius: radius })
    entry (ok (get capacity entry))
    ERR_INVALID_RADIUS
  )
)

;; Get total counts
(define-read-only (get-crane-count)
  (ok (var-get crane-counter))
)

(define-read-only (get-lift-count)
  (ok (var-get lift-counter))
)

(define-read-only (get-violation-count)
  (ok (var-get violation-counter))
)

;; private functions

;; Internal function to check load compliance
(define-private (check-load-compliance-internal (crane-id uint) (planned-load uint) (planned-radius uint))
  (let
    (
      (crane (map-get? cranes { crane-id: crane-id }))
      (chart-entry (map-get? load-chart-entries { crane-id: crane-id, radius: planned-radius }))
    )
    (match crane crane-data
      (match chart-entry entry-data
        (let
          (
            (rated-capacity (get capacity entry-data))
            (safe-capacity (/ (* rated-capacity SAFETY_FACTOR) PERCENTAGE_BASE))
          )
          (and
            (<= planned-radius (get max-radius crane-data))
            (>= planned-radius (get min-radius crane-data))
            (<= planned-load safe-capacity)
          )
        )
        false  ;; No load chart entry for this radius
      )
      false  ;; Crane not found
    )
  )
)

