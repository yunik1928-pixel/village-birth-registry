;; Village Birth Registry Smart Contract
;; Blockchain-based decentralized birth registration system for rural communities

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-invalid-record (err u102))
(define-constant err-record-exists (err u103))
(define-constant err-record-not-found (err u104))
(define-constant err-invalid-input (err u105))
(define-constant err-already-verified (err u106))
(define-constant err-not-registrar (err u107))
(define-constant err-already-registrar (err u108))
(define-constant err-invalid-date (err u109))
(define-constant err-witness-limit (err u110))

;; Data Variables
(define-data-var registry-initialized bool false)
(define-data-var total-births uint u0)
(define-data-var registry-name (string-ascii 100) "Village Birth Registry")
(define-data-var max-witnesses uint u5)

;; Data Maps
(define-map birth-records
  { record-id: uint }
  {
    child-name: (string-utf8 100),
    gender: (string-ascii 10),
    birth-date: uint,
    birth-time: uint,
    birth-place: (string-utf8 100),
    district: (string-utf8 50),
    mother-name: (string-utf8 100),
    father-name: (string-utf8 100),
    mother-id: (string-ascii 50),
    father-id: (string-ascii 50),
    registrar: principal,
    registration-timestamp: uint,
    verified: bool,
    verification-timestamp: uint,
    record-hash: (buff 32)
  }
)

(define-map registrars
  { registrar: principal }
  {
    name: (string-utf8 100),
    designation: (string-ascii 50),
    authorized-by: principal,
    authorized-at: uint,
    active: bool,
    records-created: uint
  }
)

(define-map witnesses
  { record-id: uint, witness-index: uint }
  {
    witness-name: (string-utf8 100),
    witness-id: (string-ascii 50),
    witness-address: (string-utf8 200),
    added-at: uint
  }
)

(define-map record-amendments
  { record-id: uint, amendment-index: uint }
  {
    amended-by: principal,
    amendment-reason: (string-utf8 200),
    amendment-date: uint,
    previous-hash: (buff 32)
  }
)

(define-map child-to-record
  { child-name-hash: (buff 32), birth-date: uint }
  { record-id: uint }
)

(define-map registrar-stats
  { registrar: principal }
  {
    total-registrations: uint,
    verified-records: uint,
    last-activity: uint
  }
)

(define-map witness-count
  { record-id: uint }
  { count: uint }
)

(define-map amendment-count
  { record-id: uint }
  { count: uint }
)

;; Private Functions
(define-private (is-registrar (account principal))
  (match (map-get? registrars { registrar: account })
    registrar-data (get active registrar-data)
    false
  )
)

(define-private (increment-birth-count)
  (let ((current-count (var-get total-births)))
    (var-set total-births (+ current-count u1))
    current-count
  )
)

(define-private (calculate-record-hash 
  (child-name (string-utf8 100))
  (birth-date uint)
  (mother-id (string-ascii 50))
  (father-id (string-ascii 50)))
  (sha256 (concat 
    (concat (unwrap-panic (to-consensus-buff? child-name)) (unwrap-panic (to-consensus-buff? birth-date)))
    (concat (unwrap-panic (to-consensus-buff? mother-id)) (unwrap-panic (to-consensus-buff? father-id)))
  ))
)

(define-private (update-registrar-stats (registrar principal) (verified bool) (current-block uint))
  (let (
    (current-stats (default-to 
      { total-registrations: u0, verified-records: u0, last-activity: u0 }
      (map-get? registrar-stats { registrar: registrar })
    ))
  )
    (map-set registrar-stats
      { registrar: registrar }
      {
        total-registrations: (+ (get total-registrations current-stats) u1),
        verified-records: (if verified 
          (+ (get verified-records current-stats) u1)
          (get verified-records current-stats)
        ),
        last-activity: current-block
      }
    )
    true
  )
)

;; Public Functions - Administrative
(define-public (initialize-registry (name (string-ascii 100)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (var-get registry-initialized)) err-record-exists)
    (var-set registry-initialized true)
    (var-set registry-name name)
    (map-set registrars
      { registrar: contract-owner }
      {
        name: u"Contract Owner",
        designation: "ADMIN",
        authorized-by: contract-owner,
        authorized-at: stacks-block-height,
        active: true,
        records-created: u0
      }
    )
    (ok true)
  )
)

(define-public (add-registrar 
  (registrar principal) 
  (name (string-utf8 100)) 
  (designation (string-ascii 50)))
  (begin
    (asserts! (is-registrar tx-sender) err-not-authorized)
    (asserts! (is-none (map-get? registrars { registrar: registrar })) err-already-registrar)
    (map-set registrars
      { registrar: registrar }
      {
        name: name,
        designation: designation,
        authorized-by: tx-sender,
        authorized-at: stacks-block-height,
        active: true,
        records-created: u0
      }
    )
    (ok true)
  )
)

(define-public (remove-registrar (registrar principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (is-eq registrar contract-owner)) err-not-authorized)
    (match (map-get? registrars { registrar: registrar })
      registrar-data
        (begin
          (map-set registrars
            { registrar: registrar }
            (merge registrar-data { active: false })
          )
          (ok true)
        )
      err-record-not-found
    )
  )
)

(define-public (reactivate-registrar (registrar principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? registrars { registrar: registrar })
      registrar-data
        (begin
          (map-set registrars
            { registrar: registrar }
            (merge registrar-data { active: true })
          )
          (ok true)
        )
      err-record-not-found
    )
  )
)

;; Public Functions - Birth Registration
(define-public (register-birth
  (child-name (string-utf8 100))
  (gender (string-ascii 10))
  (birth-date uint)
  (birth-time uint)
  (birth-place (string-utf8 100))
  (district (string-utf8 50))
  (mother-name (string-utf8 100))
  (father-name (string-utf8 100))
  (mother-id (string-ascii 50))
  (father-id (string-ascii 50)))
  (let (
    (record-id (+ (var-get total-births) u1))
    (record-hash (calculate-record-hash child-name birth-date mother-id father-id))
  )
    (asserts! (is-registrar tx-sender) err-not-registrar)
    (asserts! (> (len child-name) u0) err-invalid-input)
    (asserts! (> (len mother-name) u0) err-invalid-input)
    (asserts! (> birth-date u0) err-invalid-date)
    (asserts! (<= birth-date stacks-block-height) err-invalid-date)
    
    (map-set birth-records
      { record-id: record-id }
      {
        child-name: child-name,
        gender: gender,
        birth-date: birth-date,
        birth-time: birth-time,
        birth-place: birth-place,
        district: district,
        mother-name: mother-name,
        father-name: father-name,
        mother-id: mother-id,
        father-id: father-id,
        registrar: tx-sender,
        registration-timestamp: stacks-block-height,
        verified: false,
        verification-timestamp: u0,
        record-hash: record-hash
      }
    )
    
    (map-set child-to-record
      { child-name-hash: (sha256 (unwrap-panic (to-consensus-buff? child-name))), birth-date: birth-date }
      { record-id: record-id }
    )
    
    (map-set witness-count { record-id: record-id } { count: u0 })
    (map-set amendment-count { record-id: record-id } { count: u0 })
    
    (update-registrar-stats tx-sender false stacks-block-height)
    (increment-birth-count)
    (ok record-id)
  )
)

(define-public (add-witness
  (record-id uint)
  (witness-name (string-utf8 100))
  (witness-id (string-ascii 50))
  (witness-address (string-utf8 200)))
  (let (
    (current-count (default-to { count: u0 } (map-get? witness-count { record-id: record-id })))
    (witness-index (get count current-count))
  )
    (asserts! (is-registrar tx-sender) err-not-registrar)
    (asserts! (is-some (map-get? birth-records { record-id: record-id })) err-record-not-found)
    (asserts! (< witness-index (var-get max-witnesses)) err-witness-limit)
    (asserts! (> (len witness-name) u0) err-invalid-input)
    
    (map-set witnesses
      { record-id: record-id, witness-index: witness-index }
      {
        witness-name: witness-name,
        witness-id: witness-id,
        witness-address: witness-address,
        added-at: stacks-block-height
      }
    )
    
    (map-set witness-count
      { record-id: record-id }
      { count: (+ witness-index u1) }
    )
    
    (ok witness-index)
  )
)

(define-public (verify-record (record-id uint))
  (begin
    (asserts! (is-registrar tx-sender) err-not-registrar)
    (match (map-get? birth-records { record-id: record-id })
      record
        (begin
          (asserts! (not (get verified record)) err-already-verified)
          (map-set birth-records
            { record-id: record-id }
            (merge record {
              verified: true,
              verification-timestamp: stacks-block-height
            })
          )
          (ok true)
        )
      err-record-not-found
    )
  )
)

(define-public (amend-record
  (record-id uint)
  (amendment-reason (string-utf8 200))
  (new-hash (buff 32)))
  (let (
    (current-count (default-to { count: u0 } (map-get? amendment-count { record-id: record-id })))
    (amendment-index (get count current-count))
  )
    (asserts! (is-registrar tx-sender) err-not-registrar)
    (match (map-get? birth-records { record-id: record-id })
      record
        (begin
          (map-set record-amendments
            { record-id: record-id, amendment-index: amendment-index }
            {
              amended-by: tx-sender,
              amendment-reason: amendment-reason,
              amendment-date: stacks-block-height,
              previous-hash: (get record-hash record)
            }
          )
          (map-set birth-records
            { record-id: record-id }
            (merge record { record-hash: new-hash })
          )
          (map-set amendment-count
            { record-id: record-id }
            { count: (+ amendment-index u1) }
          )
          (ok amendment-index)
        )
      err-record-not-found
    )
  )
)

;; Read-only Functions
(define-read-only (get-birth-record (record-id uint))
  (ok (map-get? birth-records { record-id: record-id }))
)

(define-read-only (get-witness (record-id uint) (witness-index uint))
  (ok (map-get? witnesses { record-id: record-id, witness-index: witness-index }))
)

(define-read-only (get-amendment (record-id uint) (amendment-index uint))
  (ok (map-get? record-amendments { record-id: record-id, amendment-index: amendment-index }))
)

(define-read-only (get-registrar-info (registrar principal))
  (ok (map-get? registrars { registrar: registrar }))
)

(define-read-only (get-registrar-statistics (registrar principal))
  (ok (map-get? registrar-stats { registrar: registrar }))
)

(define-read-only (get-total-births)
  (ok (var-get total-births))
)

(define-read-only (get-witness-count (record-id uint))
  (ok (map-get? witness-count { record-id: record-id }))
)

(define-read-only (get-amendment-count (record-id uint))
  (ok (map-get? amendment-count { record-id: record-id }))
)

(define-read-only (verify-certificate (record-id uint) (expected-hash (buff 32)))
  (match (map-get? birth-records { record-id: record-id })
    record
      (ok (is-eq (get record-hash record) expected-hash))
    (ok false)
  )
)

(define-read-only (is-record-verified (record-id uint))
  (match (map-get? birth-records { record-id: record-id })
    record (ok (get verified record))
    (ok false)
  )
)

(define-read-only (get-registry-name)
  (ok (var-get registry-name))
)

(define-read-only (is-registry-initialized)
  (ok (var-get registry-initialized))
)

(define-read-only (check-registrar-status (account principal))
  (ok (is-registrar account))
)

(define-read-only (get-contract-owner)
  (ok contract-owner)
)

(define-read-only (get-max-witnesses)
  (ok (var-get max-witnesses))
)

;; title: birth-registry
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

