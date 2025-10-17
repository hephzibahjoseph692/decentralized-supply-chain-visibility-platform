;; Supply Chain Analytics Engine Contract
;; Analyzes supply chain performance and bottlenecks

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-input (err u102))

;; Data Variables
(define-data-var total-analyses uint u0)
(define-data-var system-active bool true)

;; Data Maps
(define-map analytics-data
  { data-id: uint }
  {
    metric-name: (string-ascii 50),
    metric-value: uint,
    recorded-date: uint,
    data-source: principal
  }
)

(define-map bottleneck-data
  { bottleneck-id: uint }
  {
    location: (string-ascii 100),
    severity: uint,
    impact-cost: uint,
    identified-date: uint
  }
)

(define-map optimization-opportunities
  { opportunity-id: uint }
  {
    description: (string-ascii 200),
    potential-savings: uint,
    priority: uint,
    created-date: uint
  }
)

;; Private Functions
(define-private (calculate-priority (savings uint) (effort uint))
  (if (> savings u10000)
      (if (< effort u3) u5 u4)
      (if (< effort u2) u3 u2)
  )
)

;; Public Functions
(define-public (record-analytics-data (data-id uint) (metric-name (string-ascii 50)) (metric-value uint))
  (begin
    (asserts! (var-get system-active) (err u500))
    (asserts! (> metric-value u0) err-invalid-input)
    
    (map-set analytics-data
      { data-id: data-id }
      {
        metric-name: metric-name,
        metric-value: metric-value,
        recorded-date: stacks-block-height,
        data-source: tx-sender
      }
    )
    
    (var-set total-analyses (+ (var-get total-analyses) u1))
    (ok data-id)
  )
)

(define-public (identify-bottleneck (bottleneck-id uint) (location (string-ascii 100)) (severity uint) (impact-cost uint))
  (begin
    (asserts! (var-get system-active) (err u500))
    (asserts! (and (>= severity u1) (<= severity u5)) err-invalid-input)
    
    (map-set bottleneck-data
      { bottleneck-id: bottleneck-id }
      {
        location: location,
        severity: severity,
        impact-cost: impact-cost,
        identified-date: stacks-block-height
      }
    )
    
    (ok bottleneck-id)
  )
)

(define-public (create-optimization-opportunity (opportunity-id uint) (description (string-ascii 200)) (potential-savings uint) (effort uint))
  (let (
    (priority (calculate-priority potential-savings effort))
  )
    (asserts! (var-get system-active) (err u500))
    (asserts! (> potential-savings u0) err-invalid-input)
    
    (map-set optimization-opportunities
      { opportunity-id: opportunity-id }
      {
        description: description,
        potential-savings: potential-savings,
        priority: priority,
        created-date: stacks-block-height
      }
    )
    
    (ok opportunity-id)
  )
)

;; Read-only Functions
(define-read-only (get-analytics-data (data-id uint))
  (map-get? analytics-data { data-id: data-id })
)

(define-read-only (get-bottleneck-data (bottleneck-id uint))
  (map-get? bottleneck-data { bottleneck-id: bottleneck-id })
)

(define-read-only (get-optimization-opportunity (opportunity-id uint))
  (map-get? optimization-opportunities { opportunity-id: opportunity-id })
)

(define-read-only (get-system-stats)
  {
    total-analyses: (var-get total-analyses),
    system-active: (var-get system-active)
  }
)

;; System control
(define-public (toggle-system-status)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set system-active (not (var-get system-active)))
    (ok (var-get system-active))
  )
)