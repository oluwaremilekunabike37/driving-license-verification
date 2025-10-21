;; License Verifier Smart Contract
;; Verifies driving license authenticity and current status including suspensions and restrictions

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-license (err u102))
(define-constant err-expired (err u103))
(define-constant err-suspended (err u104))
(define-constant err-revoked (err u105))
(define-constant err-unauthorized (err u106))
(define-constant err-invalid-authority (err u107))
(define-constant err-already-exists (err u108))

;; License Status Constants
(define-constant status-active u1)
(define-constant status-expired u2)
(define-constant status-suspended u3)
(define-constant status-revoked u4)
(define-constant status-restricted u5)

;; Data Variables
(define-data-var next-license-id uint u1)
(define-data-var total-licenses uint u0)
(define-data-var total-verifications uint u0)

;; Data Maps
;; License information storage
(define-map licenses
  { license-id: uint }
  {
    holder-address: principal,
    license-number: (string-ascii 20),
    full-name: (string-ascii 100),
    date-of-birth: uint,
    issue-date: uint,
    expiry-date: uint,
    status: uint,
    license-class: (string-ascii 10),
    restrictions: (list 10 (string-ascii 50)),
    issuing-authority: principal,
    last-updated: uint
  }
)

;; License number to ID mapping
(define-map license-number-to-id
  { license-number: (string-ascii 20) }
  { license-id: uint }
)

;; Holder address to license ID mapping
(define-map holder-to-license
  { holder: principal }
  { license-id: uint }
)

;; Authorized authorities (DMVs, government agencies)
(define-map authorized-authorities
  { authority: principal }
  { 
    name: (string-ascii 100),
    jurisdiction: (string-ascii 50),
    authorized: bool,
    registration-date: uint
  }
)

;; Verification history
(define-map verification-history
  { verification-id: uint }
  {
    license-id: uint,
    verifier: principal,
    timestamp: uint,
    result: bool,
    reason: (optional (string-ascii 100))
  }
)

;; Suspension/Revocation records
(define-map enforcement-actions
  { action-id: uint }
  {
    license-id: uint,
    action-type: uint, ;; 1=suspension, 2=revocation, 3=restriction
    reason: (string-ascii 200),
    start-date: uint,
    end-date: (optional uint),
    issuing-authority: principal
  }
)

(define-data-var next-verification-id uint u1)
(define-data-var next-action-id uint u1)

;; Private Functions

;; Check if caller is authorized authority
(define-private (is-authorized-authority (authority principal))
  (match (map-get? authorized-authorities { authority: authority })
    auth-info (get authorized auth-info)
    false
  )
)

;; Get current block height as timestamp
(define-private (get-current-time)
  stacks-block-height
)

;; Check if license is expired
(define-private (is-license-expired (expiry-date uint))
  (> (get-current-time) expiry-date)
)

;; Validate license data
(define-private (validate-license-data 
                  (license-number (string-ascii 20))
                  (full-name (string-ascii 100))
                  (expiry-date uint))
  (and 
    (> (len license-number) u0)
    (> (len full-name) u0)
    (> expiry-date (get-current-time))
  )
)

;; Public Functions

;; Register a new authorized authority
(define-public (register-authority 
                 (authority principal)
                 (name (string-ascii 100))
                 (jurisdiction (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-authorities
      { authority: authority }
      {
        name: name,
        jurisdiction: jurisdiction,
        authorized: true,
        registration-date: (get-current-time)
      }
    )
    (ok true)
  )
)

;; Issue a new driving license
(define-public (issue-license
                 (holder-address principal)
                 (license-number (string-ascii 20))
                 (full-name (string-ascii 100))
                 (date-of-birth uint)
                 (expiry-date uint)
                 (license-class (string-ascii 10))
                 (restrictions (list 10 (string-ascii 50))))
  (let
    (
      (license-id (var-get next-license-id))
      (current-time (get-current-time))
    )
    (begin
      ;; Verify caller is authorized authority
      (asserts! (is-authorized-authority tx-sender) err-unauthorized)
      
      ;; Validate input data
      (asserts! (validate-license-data license-number full-name expiry-date) err-invalid-license)
      
      ;; Check license number doesn't already exist
      (asserts! (is-none (map-get? license-number-to-id { license-number: license-number })) err-already-exists)
      
      ;; Store license information
      (map-set licenses
        { license-id: license-id }
        {
          holder-address: holder-address,
          license-number: license-number,
          full-name: full-name,
          date-of-birth: date-of-birth,
          issue-date: current-time,
          expiry-date: expiry-date,
          status: status-active,
          license-class: license-class,
          restrictions: restrictions,
          issuing-authority: tx-sender,
          last-updated: current-time
        }
      )
      
      ;; Create mappings
      (map-set license-number-to-id
        { license-number: license-number }
        { license-id: license-id }
      )
      
      (map-set holder-to-license
        { holder: holder-address }
        { license-id: license-id }
      )
      
      ;; Update counters
      (var-set next-license-id (+ license-id u1))
      (var-set total-licenses (+ (var-get total-licenses) u1))
      
      (ok license-id)
    )
  )
)

;; Verify license by license number
(define-public (verify-license-by-number (license-number (string-ascii 20)))
  (let
    (
      (license-id-result (map-get? license-number-to-id { license-number: license-number }))
      (verification-id (var-get next-verification-id))
      (current-time (get-current-time))
    )
    (match license-id-result
      license-mapping
        (let
          (
            (license-id (get license-id license-mapping))
            (license-info (unwrap! (map-get? licenses { license-id: license-id }) err-not-found))
          )
          (let
            (
              (is-valid (and
                (is-eq (get status license-info) status-active)
                (not (is-license-expired (get expiry-date license-info)))
              ))
              (reason (if is-valid
                        none
                        (some "License invalid, expired, or suspended")
              ))
            )
            ;; Record verification attempt
            (map-set verification-history
              { verification-id: verification-id }
              {
                license-id: license-id,
                verifier: tx-sender,
                timestamp: current-time,
                result: is-valid,
                reason: reason
              }
            )
            
            (var-set next-verification-id (+ verification-id u1))
            (var-set total-verifications (+ (var-get total-verifications) u1))
            
            (ok {
              valid: is-valid,
              license-info: license-info,
              verification-id: verification-id
            })
          )
        )
      err-not-found
    )
  )
)

;; Update license status (suspend, revoke, reactivate)
(define-public (update-license-status
                 (license-number (string-ascii 20))
                 (new-status uint)
                 (reason (string-ascii 200)))
  (let
    (
      (license-id-result (map-get? license-number-to-id { license-number: license-number }))
      (action-id (var-get next-action-id))
      (current-time (get-current-time))
    )
    (begin
      ;; Verify caller is authorized authority
      (asserts! (is-authorized-authority tx-sender) err-unauthorized)
      
      (match license-id-result
        license-mapping
          (let
            (
              (license-id (get license-id license-mapping))
              (license-info (unwrap! (map-get? licenses { license-id: license-id }) err-not-found))
            )
            (begin
              ;; Update license status
              (map-set licenses
                { license-id: license-id }
                (merge license-info {
                  status: new-status,
                  last-updated: current-time
                })
              )
              
              ;; Record enforcement action
              (map-set enforcement-actions
                { action-id: action-id }
                {
                  license-id: license-id,
                  action-type: new-status,
                  reason: reason,
                  start-date: current-time,
                  end-date: none,
                  issuing-authority: tx-sender
                }
              )
              
              (var-set next-action-id (+ action-id u1))
              
              (ok true)
            )
          )
        err-not-found
      )
    )
  )
)

;; Renew license
(define-public (renew-license
                 (license-number (string-ascii 20))
                 (new-expiry-date uint))
  (let
    (
      (license-id-result (map-get? license-number-to-id { license-number: license-number }))
      (current-time (get-current-time))
    )
    (begin
      ;; Verify caller is authorized authority
      (asserts! (is-authorized-authority tx-sender) err-unauthorized)
      
      ;; Validate new expiry date
      (asserts! (> new-expiry-date current-time) err-invalid-license)
      
      (match license-id-result
        license-mapping
          (let
            (
              (license-id (get license-id license-mapping))
              (license-info (unwrap! (map-get? licenses { license-id: license-id }) err-not-found))
            )
            (begin
              ;; Update license with new expiry date and active status
              (map-set licenses
                { license-id: license-id }
                (merge license-info {
                  expiry-date: new-expiry-date,
                  status: status-active,
                  last-updated: current-time
                })
              )
              
              (ok true)
            )
          )
        err-not-found
      )
    )
  )
)

;; Read-only functions

;; Get license information by number
(define-read-only (get-license-by-number (license-number (string-ascii 20)))
  (match (map-get? license-number-to-id { license-number: license-number })
    license-mapping
      (let
        (
          (license-id (get license-id license-mapping))
        )
        (map-get? licenses { license-id: license-id })
      )
    none
  )
)

;; Get license information by holder
(define-read-only (get-license-by-holder (holder principal))
  (match (map-get? holder-to-license { holder: holder })
    holder-mapping
      (let
        (
          (license-id (get license-id holder-mapping))
        )
        (map-get? licenses { license-id: license-id })
      )
    none
  )
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-licenses: (var-get total-licenses),
    total-verifications: (var-get total-verifications),
    next-license-id: (var-get next-license-id)
  }
)

;; Check if authority is authorized
(define-read-only (is-authority-authorized (authority principal))
  (is-authorized-authority authority)
)

;; Get verification history
(define-read-only (get-verification (verification-id uint))
  (map-get? verification-history { verification-id: verification-id })
)
