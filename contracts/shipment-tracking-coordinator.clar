;; Shipment Tracking Coordinator Contract
;; Coordinates real-time shipment tracking across supply chain partners,
;; monitors cargo status, tracks delivery milestones, manages exceptions,
;; and provides comprehensive visibility to all stakeholders

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-input (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-already-exists (err u105))

;; Shipment status constants
(define-constant status-created u1)
(define-constant status-in-transit u2)
(define-constant status-at-checkpoint u3)
(define-constant status-delayed u4)
(define-constant status-delivered u5)
(define-constant status-exception u6)

;; Data Variables
(define-data-var shipment-id-counter uint u0)
(define-data-var total-shipments uint u0)
(define-data-var total-partners uint u0)
(define-data-var system-active bool true)

;; Data Maps

;; Shipment records with comprehensive tracking
(define-map shipments
  { shipment-id: uint }
  {
    origin: (string-ascii 100),
    destination: (string-ascii 100),
    shipper: principal,
    carrier: principal,
    receiver: principal,
    status: uint,
    created-date: uint,
    expected-delivery: uint,
    actual-delivery: (optional uint),
    cargo-value: uint,
    tracking-active: bool
  }
)

;; Supply chain partners registry
(define-map partners
  { partner: principal }
  {
    company-name: (string-ascii 50),
    partner-type: (string-ascii 20), ;; "shipper", "carrier", "receiver", "warehouse"
    active: bool,
    registered-date: uint,
    performance-rating: uint,
    total-shipments: uint
  }
)

;; Shipment milestones and checkpoints
(define-map shipment-milestones
  { shipment-id: uint, milestone-id: uint }
  {
    location: (string-ascii 100),
    timestamp: uint,
    status: uint,
    notes: (string-ascii 200),
    recorded-by: principal,
    verified: bool
  }
)

;; Exception and incident tracking
(define-map shipment-exceptions
  { shipment-id: uint, exception-id: uint }
  {
    exception-type: (string-ascii 50), ;; "delay", "damage", "lost", "customs", "weather"
    severity: uint, ;; 1-5 scale
    description: (string-ascii 300),
    reported-by: principal,
    reported-date: uint,
    resolved: bool,
    resolution-date: (optional uint)
  }
)

;; Stakeholder access permissions
(define-map access-permissions
  { shipment-id: uint, stakeholder: principal }
  {
    permission-level: uint, ;; 1=view-only, 2=update-status, 3=full-control
    granted-by: principal,
    granted-date: uint,
    active: bool
  }
)

;; Delivery confirmations
(define-map delivery-confirmations
  { shipment-id: uint }
  {
    confirmed-by: principal,
    confirmation-date: uint,
    delivery-condition: (string-ascii 100),
    signature-hash: (string-ascii 64),
    final-location: (string-ascii 100)
  }
)

;; Performance metrics per partner
(define-map partner-metrics
  { partner: principal }
  {
    on-time-deliveries: uint,
    total-deliveries: uint,
    average-delay-hours: uint,
    exception-count: uint,
    last-updated: uint
  }
)

;; Private Functions

;; Validate shipment status transition
(define-private (valid-status-transition (current-status uint) (new-status uint))
  (or
    (and (is-eq current-status status-created) (or (is-eq new-status status-in-transit) (is-eq new-status status-exception)))
    (and (is-eq current-status status-in-transit) (or (is-eq new-status status-at-checkpoint) (is-eq new-status status-delayed) (is-eq new-status status-delivered) (is-eq new-status status-exception)))
    (and (is-eq current-status status-at-checkpoint) (or (is-eq new-status status-in-transit) (is-eq new-status status-delayed) (is-eq new-status status-delivered) (is-eq new-status status-exception)))
    (and (is-eq current-status status-delayed) (or (is-eq new-status status-in-transit) (is-eq new-status status-delivered) (is-eq new-status status-exception)))
    (and (is-eq current-status status-exception) (or (is-eq new-status status-in-transit) (is-eq new-status status-delivered)))
  )
)

;; Calculate delivery performance score
(define-private (calculate-performance-score (on-time uint) (total uint) (exceptions uint))
  (if (is-eq total u0)
      u50 ;; Default score for new partners
      (let (
        (on-time-percentage (/ (* on-time u100) total))
        (exception-penalty (if (> (* exceptions u5) u30) u30 (* exceptions u5)))
      )
        (if (>= on-time-percentage exception-penalty)
            (- on-time-percentage exception-penalty)
            u1
        )
      )
  )
)

;; Validate partner permissions for shipment
(define-private (has-permission (shipment-id uint) (partner principal) (required-level uint))
  (match (map-get? access-permissions { shipment-id: shipment-id, stakeholder: partner })
    permission (and (get active permission) (>= (get permission-level permission) required-level))
    false
  )
)

;; Calculate estimated delay
(define-private (calculate-delay-hours (expected uint) (actual uint))
  (if (> actual expected)
      (/ (- actual expected) u144) ;; Convert blocks to approximate hours
      u0
  )
)

;; Public Functions

;; Register supply chain partner
(define-public (register-partner (partner principal) (company-name (string-ascii 50)) (partner-type (string-ascii 20)))
  (begin
    (asserts! (var-get system-active) (err u500))
    (asserts! (is-none (map-get? partners { partner: partner })) err-already-exists)
    
    (map-set partners
      { partner: partner }
      {
        company-name: company-name,
        partner-type: partner-type,
        active: true,
        registered-date: stacks-block-height,
        performance-rating: u50,
        total-shipments: u0
      }
    )
    
    ;; Initialize performance metrics
    (map-set partner-metrics
      { partner: partner }
      {
        on-time-deliveries: u0,
        total-deliveries: u0,
        average-delay-hours: u0,
        exception-count: u0,
        last-updated: stacks-block-height
      }
    )
    
    (var-set total-partners (+ (var-get total-partners) u1))
    (ok true)
  )
)

;; Create new shipment
(define-public (create-shipment (origin (string-ascii 100)) (destination (string-ascii 100)) (carrier principal) (receiver principal) (expected-delivery uint) (cargo-value uint))
  (let (
    (shipment-id (+ (var-get shipment-id-counter) u1))
    (shipper tx-sender)
  )
    (asserts! (var-get system-active) (err u500))
    (asserts! (is-some (map-get? partners { partner: shipper })) err-unauthorized)
    (asserts! (is-some (map-get? partners { partner: carrier })) err-unauthorized)
    (asserts! (> expected-delivery stacks-block-height) err-invalid-input)
    (asserts! (> cargo-value u0) err-invalid-input)
    
    ;; Create shipment record
    (map-set shipments
      { shipment-id: shipment-id }
      {
        origin: origin,
        destination: destination,
        shipper: shipper,
        carrier: carrier,
        receiver: receiver,
        status: status-created,
        created-date: stacks-block-height,
        expected-delivery: expected-delivery,
        actual-delivery: none,
        cargo-value: cargo-value,
        tracking-active: true
      }
    )
    
    ;; Grant access permissions to involved parties
    (map-set access-permissions { shipment-id: shipment-id, stakeholder: shipper } { permission-level: u3, granted-by: shipper, granted-date: stacks-block-height, active: true })
    (map-set access-permissions { shipment-id: shipment-id, stakeholder: carrier } { permission-level: u2, granted-by: shipper, granted-date: stacks-block-height, active: true })
    (map-set access-permissions { shipment-id: shipment-id, stakeholder: receiver } { permission-level: u1, granted-by: shipper, granted-date: stacks-block-height, active: true })
    
    (var-set shipment-id-counter shipment-id)
    (var-set total-shipments (+ (var-get total-shipments) u1))
    
    (ok shipment-id)
  )
)

;; Update shipment status
(define-public (update-shipment-status (shipment-id uint) (new-status uint))
  (let (
    (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) err-not-found))
    (current-status (get status shipment))
  )
    (asserts! (var-get system-active) (err u500))
    (asserts! (has-permission shipment-id tx-sender u2) err-unauthorized)
    (asserts! (valid-status-transition current-status new-status) err-invalid-status)
    
    ;; Update shipment status
    (map-set shipments
      { shipment-id: shipment-id }
      (merge shipment {
        status: new-status,
        actual-delivery: (if (is-eq new-status status-delivered) (some stacks-block-height) (get actual-delivery shipment))
      })
    )
    
    (ok true)
  )
)

;; Add shipment milestone
(define-public (add-milestone (shipment-id uint) (milestone-id uint) (location (string-ascii 100)) (status uint) (notes (string-ascii 200)))
  (begin
    (asserts! (var-get system-active) (err u500))
    (asserts! (is-some (map-get? shipments { shipment-id: shipment-id })) err-not-found)
    (asserts! (has-permission shipment-id tx-sender u2) err-unauthorized)
    (asserts! (is-none (map-get? shipment-milestones { shipment-id: shipment-id, milestone-id: milestone-id })) err-already-exists)
    
    (map-set shipment-milestones
      { shipment-id: shipment-id, milestone-id: milestone-id }
      {
        location: location,
        timestamp: stacks-block-height,
        status: status,
        notes: notes,
        recorded-by: tx-sender,
        verified: false
      }
    )
    
    (ok milestone-id)
  )
)

;; Report shipment exception
(define-public (report-exception (shipment-id uint) (exception-id uint) (exception-type (string-ascii 50)) (severity uint) (description (string-ascii 300)))
  (begin
    (asserts! (var-get system-active) (err u500))
    (asserts! (is-some (map-get? shipments { shipment-id: shipment-id })) err-not-found)
    (asserts! (has-permission shipment-id tx-sender u2) err-unauthorized)
    (asserts! (and (>= severity u1) (<= severity u5)) err-invalid-input)
    (asserts! (is-none (map-get? shipment-exceptions { shipment-id: shipment-id, exception-id: exception-id })) err-already-exists)
    
    (map-set shipment-exceptions
      { shipment-id: shipment-id, exception-id: exception-id }
      {
        exception-type: exception-type,
        severity: severity,
        description: description,
        reported-by: tx-sender,
        reported-date: stacks-block-height,
        resolved: false,
        resolution-date: none
      }
    )
    
    ;; Update shipment status to exception if severe
    (if (>= severity u4)
        (try! (update-shipment-status shipment-id status-exception))
        true
    )
    
    (ok exception-id)
  )
)

;; Confirm delivery
(define-public (confirm-delivery (shipment-id uint) (delivery-condition (string-ascii 100)) (signature-hash (string-ascii 64)) (final-location (string-ascii 100)))
  (let (
    (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) err-not-found))
  )
    (asserts! (var-get system-active) (err u500))
    (asserts! (or (is-eq tx-sender (get receiver shipment)) (is-eq tx-sender (get carrier shipment))) err-unauthorized)
    (asserts! (is-none (map-get? delivery-confirmations { shipment-id: shipment-id })) err-already-exists)
    
    ;; Record delivery confirmation
    (map-set delivery-confirmations
      { shipment-id: shipment-id }
      {
        confirmed-by: tx-sender,
        confirmation-date: stacks-block-height,
        delivery-condition: delivery-condition,
        signature-hash: signature-hash,
        final-location: final-location
      }
    )
    
    ;; Update shipment status to delivered
    (try! (update-shipment-status shipment-id status-delivered))
    
    ;; Update partner performance metrics
    (let (
      (carrier (get carrier shipment))
      (expected-delivery (get expected-delivery shipment))
      (actual-delivery stacks-block-height)
      (is-on-time (<= actual-delivery expected-delivery))
      (current-metrics (default-to
        { on-time-deliveries: u0, total-deliveries: u0, average-delay-hours: u0, exception-count: u0, last-updated: u0 }
        (map-get? partner-metrics { partner: carrier })
      ))
    )
      (map-set partner-metrics
        { partner: carrier }
        {
          on-time-deliveries: (if is-on-time (+ (get on-time-deliveries current-metrics) u1) (get on-time-deliveries current-metrics)),
          total-deliveries: (+ (get total-deliveries current-metrics) u1),
          average-delay-hours: (calculate-delay-hours expected-delivery actual-delivery),
          exception-count: (get exception-count current-metrics),
          last-updated: stacks-block-height
        }
      )
    )
    
    (ok true)
  )
)

;; Read-only Functions

;; Get shipment details
(define-read-only (get-shipment (shipment-id uint))
  (map-get? shipments { shipment-id: shipment-id })
)

;; Get partner information
(define-read-only (get-partner (partner principal))
  (map-get? partners { partner: partner })
)

;; Get shipment milestone
(define-read-only (get-milestone (shipment-id uint) (milestone-id uint))
  (map-get? shipment-milestones { shipment-id: shipment-id, milestone-id: milestone-id })
)

;; Get shipment exception
(define-read-only (get-exception (shipment-id uint) (exception-id uint))
  (map-get? shipment-exceptions { shipment-id: shipment-id, exception-id: exception-id })
)

;; Get delivery confirmation
(define-read-only (get-delivery-confirmation (shipment-id uint))
  (map-get? delivery-confirmations { shipment-id: shipment-id })
)

;; Get partner performance metrics
(define-read-only (get-partner-metrics (partner principal))
  (map-get? partner-metrics { partner: partner })
)

;; Get system statistics
(define-read-only (get-system-stats)
  {
    total-shipments: (var-get total-shipments),
    total-partners: (var-get total-partners),
    active-shipments: (var-get shipment-id-counter),
    system-active: (var-get system-active)
  }
)

;; System control functions (owner only)

;; Toggle system status
(define-public (toggle-system-status)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set system-active (not (var-get system-active)))
    (ok (var-get system-active))
  )
)

