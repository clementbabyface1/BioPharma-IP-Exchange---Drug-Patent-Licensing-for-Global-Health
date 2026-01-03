;; BioPharma IP Exchange - Drug Patent Licensing for Global Health
;; A decentralized platform for licensing pharmaceutical intellectual property

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-price (err u104))
(define-constant err-insufficient-funds (err u105))
(define-constant err-license-expired (err u106))
(define-constant err-license-active (err u107))
(define-constant err-invalid-duration (err u108))
(define-constant err-not-approved (err u109))
(define-constant err-patent-not-active (err u110))

;; Data Variables
(define-data-var patent-nonce uint u0)
(define-data-var license-nonce uint u0)
(define-data-var platform-fee-percentage uint u250) ;; 2.5% (basis points)

;; Patent Status
(define-constant status-pending u0)
(define-constant status-active u1)
(define-constant status-suspended u2)
(define-constant status-expired u3)

;; License Types
(define-constant license-exclusive u1)
(define-constant license-non-exclusive u2)
(define-constant license-humanitarian u3) ;; Special pricing for developing nations

;; Data Maps

;; Patent Registry
(define-map patents
  { patent-id: uint }
  {
    owner: principal,
    patent-name: (string-ascii 100),
    drug-name: (string-ascii 100),
    therapeutic-area: (string-ascii 50),
    description: (string-utf8 500),
    license-price: uint,
    humanitarian-price: uint, ;; Discounted price for global health
    royalty-percentage: uint, ;; Basis points (e.g., 500 = 5%)
    status: uint,
    created-at: uint,
    total-licenses: uint,
    total-revenue: uint
  }
)

;; License Agreements
(define-map licenses
  { license-id: uint }
  {
    patent-id: uint,
    licensee: principal,
    license-type: uint,
    price-paid: uint,
    duration-days: uint,
    start-timestamp: uint,
    end-timestamp: uint,
    is-active: bool,
    revenue-shared: uint
  }
)

;; Patent ownership tracking
(define-map patent-owner-list
  { owner: principal, index: uint }
  { patent-id: uint }
)

(define-map owner-patent-count
  { owner: principal }
  { count: uint }
)

;; Licensee tracking
(define-map licensee-licenses
  { licensee: principal, index: uint }
  { license-id: uint }
)

(define-map licensee-license-count
  { licensee: principal }
  { count: uint }
)

;; Revenue tracking
(define-map patent-revenue-ledger
  { patent-id: uint, timestamp: uint }
  { amount: uint }
)

;; Humanitarian access registry (verified organizations)
(define-map humanitarian-organizations
  { organization: principal }
  { 
    approved: bool,
    approval-timestamp: uint,
    country: (string-ascii 50)
  }
)

;; Read-only functions

(define-read-only (get-patent (patent-id uint))
  (map-get? patents { patent-id: patent-id })
)

(define-read-only (get-license (license-id uint))
  (map-get? licenses { license-id: license-id })
)

(define-read-only (get-owner-patent-count (owner principal))
  (default-to { count: u0 } (map-get? owner-patent-count { owner: owner }))
)

(define-read-only (get-licensee-count (licensee principal))
  (default-to { count: u0 } (map-get? licensee-license-count { licensee: licensee }))
)

(define-read-only (get-owner-patent-at-index (owner principal) (index uint))
  (map-get? patent-owner-list { owner: owner, index: index })
)

(define-read-only (get-licensee-license-at-index (licensee principal) (index uint))
  (map-get? licensee-licenses { licensee: licensee, index: index })
)

(define-read-only (is-humanitarian-organization (org principal))
  (match (map-get? humanitarian-organizations { organization: org })
    entry (get approved entry)
    false
  )
)

(define-read-only (get-platform-fee)
  (var-get platform-fee-percentage)
)

(define-read-only (calculate-license-fee (price uint))
  (/ (* price (var-get platform-fee-percentage)) u10000)
)

(define-read-only (is-license-valid (license-id uint) (current-timestamp uint))
  (match (map-get? licenses { license-id: license-id })
    license-data
      (and 
        (get is-active license-data)
        (<= (get start-timestamp license-data) current-timestamp)
        (>= (get end-timestamp license-data) current-timestamp)
      )
    false
  )
)

;; Public functions

;; Register a new drug patent
(define-public (register-patent 
  (patent-name (string-ascii 100))
  (drug-name (string-ascii 100))
  (therapeutic-area (string-ascii 50))
  (description (string-utf8 500))
  (license-price uint)
  (humanitarian-price uint)
  (royalty-percentage uint)
  (created-timestamp uint))
  (let
    (
      (new-patent-id (+ (var-get patent-nonce) u1))
      (owner-count (get count (get-owner-patent-count tx-sender)))
    )
    (asserts! (> license-price u0) err-invalid-price)
    (asserts! (> humanitarian-price u0) err-invalid-price)
    (asserts! (<= humanitarian-price license-price) err-invalid-price)
    (asserts! (<= royalty-percentage u10000) err-invalid-price) ;; Max 100%
    
    ;; Create patent entry
    (map-set patents
      { patent-id: new-patent-id }
      {
        owner: tx-sender,
        patent-name: patent-name,
        drug-name: drug-name,
        therapeutic-area: therapeutic-area,
        description: description,
        license-price: license-price,
        humanitarian-price: humanitarian-price,
        royalty-percentage: royalty-percentage,
        status: status-active,
        created-at: created-timestamp,
        total-licenses: u0,
        total-revenue: u0
      }
    )
    
    ;; Track patent ownership
    (map-set patent-owner-list
      { owner: tx-sender, index: owner-count }
      { patent-id: new-patent-id }
    )
    
    (map-set owner-patent-count
      { owner: tx-sender }
      { count: (+ owner-count u1) }
    )
    
    (var-set patent-nonce new-patent-id)
    (ok new-patent-id)
  )
)

;; Purchase a license for a patent
(define-public (purchase-license 
  (patent-id uint)
  (license-type uint)
  (duration-days uint)
  (start-timestamp uint))
  (let
    (
      (patent-data (unwrap! (map-get? patents { patent-id: patent-id }) err-not-found))
      (is-humanitarian (is-humanitarian-organization tx-sender))
      (effective-price (if is-humanitarian 
                         (get humanitarian-price patent-data)
                         (get license-price patent-data)))
      (platform-fee (calculate-license-fee effective-price))
      (owner-payment (- effective-price platform-fee))
      (new-license-id (+ (var-get license-nonce) u1))
      (licensee-count (get count (get-licensee-count tx-sender)))
      (end-timestamp (+ start-timestamp (* duration-days u86400))) ;; days to seconds
    )
    (asserts! (is-eq (get status patent-data) status-active) err-patent-not-active)
    (asserts! (> duration-days u0) err-invalid-duration)
    (asserts! (<= duration-days u3650) err-invalid-duration) ;; Max 10 years
    
    ;; Transfer payment
    (try! (stx-transfer? effective-price tx-sender (get owner patent-data)))
    
    ;; Create license
    (map-set licenses
      { license-id: new-license-id }
      {
        patent-id: patent-id,
        licensee: tx-sender,
        license-type: license-type,
        price-paid: effective-price,
        duration-days: duration-days,
        start-timestamp: start-timestamp,
        end-timestamp: end-timestamp,
        is-active: true,
        revenue-shared: u0
      }
    )
    
    ;; Update patent statistics
    (map-set patents
      { patent-id: patent-id }
      (merge patent-data {
        total-licenses: (+ (get total-licenses patent-data) u1),
        total-revenue: (+ (get total-revenue patent-data) owner-payment)
      })
    )
    
    ;; Track licensee licenses
    (map-set licensee-licenses
      { licensee: tx-sender, index: licensee-count }
      { license-id: new-license-id }
    )
    
    (map-set licensee-license-count
      { licensee: tx-sender }
      { count: (+ licensee-count u1) }
    )
    
    (var-set license-nonce new-license-id)
    (ok new-license-id)
  )
)

;; Share revenue from drug sales (called by licensee)
(define-public (share-revenue 
  (license-id uint)
  (revenue-amount uint)
  (current-timestamp uint))
  (let
    (
      (license-data (unwrap! (map-get? licenses { license-id: license-id }) err-not-found))
      (patent-data (unwrap! (map-get? patents { patent-id: (get patent-id license-data) }) err-not-found))
      (royalty-amount (/ (* revenue-amount (get royalty-percentage patent-data)) u10000))
      (platform-fee (calculate-license-fee royalty-amount))
      (owner-payment (- royalty-amount platform-fee))
    )
    (asserts! (is-eq tx-sender (get licensee license-data)) err-unauthorized)
    (asserts! (is-license-valid license-id current-timestamp) err-license-expired)
    (asserts! (> revenue-amount u0) err-invalid-price)
    
    ;; Transfer royalty payment
    (try! (stx-transfer? royalty-amount tx-sender (get owner patent-data)))
    
    ;; Update license revenue tracking
    (map-set licenses
      { license-id: license-id }
      (merge license-data {
        revenue-shared: (+ (get revenue-shared license-data) royalty-amount)
      })
    )
    
    ;; Update patent revenue
    (map-set patents
      { patent-id: (get patent-id license-data) }
      (merge patent-data {
        total-revenue: (+ (get total-revenue patent-data) owner-payment)
      })
    )
    
    ;; Record revenue event
    (map-set patent-revenue-ledger
      { patent-id: (get patent-id license-data), timestamp: current-timestamp }
      { amount: owner-payment }
    )
    
    (ok royalty-amount)
  )
)

;; Revoke a license (by patent owner)
(define-public (revoke-license (license-id uint))
  (let
    (
      (license-data (unwrap! (map-get? licenses { license-id: license-id }) err-not-found))
      (patent-data (unwrap! (map-get? patents { patent-id: (get patent-id license-data) }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner patent-data)) err-unauthorized)
    (asserts! (get is-active license-data) err-license-expired)
    
    (map-set licenses
      { license-id: license-id }
      (merge license-data { is-active: false })
    )
    
    (ok true)
  )
)

;; Update patent status
(define-public (update-patent-status (patent-id uint) (new-status uint))
  (let
    (
      (patent-data (unwrap! (map-get? patents { patent-id: patent-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner patent-data)) err-unauthorized)
    
    (map-set patents
      { patent-id: patent-id }
      (merge patent-data { status: new-status })
    )
    
    (ok true)
  )
)

;; Update patent pricing
(define-public (update-patent-pricing 
  (patent-id uint)
  (new-license-price uint)
  (new-humanitarian-price uint))
  (let
    (
      (patent-data (unwrap! (map-get? patents { patent-id: patent-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner patent-data)) err-unauthorized)
    (asserts! (> new-license-price u0) err-invalid-price)
    (asserts! (<= new-humanitarian-price new-license-price) err-invalid-price)
    
    (map-set patents
      { patent-id: patent-id }
      (merge patent-data { 
        license-price: new-license-price,
        humanitarian-price: new-humanitarian-price
      })
    )
    
    (ok true)
  )
)

;; Admin functions

;; Approve humanitarian organization
(define-public (approve-humanitarian-org 
  (organization principal)
  (country (string-ascii 50))
  (approval-timestamp uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set humanitarian-organizations
      { organization: organization }
      {
        approved: true,
        approval-timestamp: approval-timestamp,
        country: country
      }
    )
    
    (ok true)
  )
)

;; Revoke humanitarian status
(define-public (revoke-humanitarian-org (organization principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set humanitarian-organizations
      { organization: organization }
      {
        approved: false,
        approval-timestamp: u0,
        country: ""
      }
    )
    
    (ok true)
  )
)

;; Update platform fee
(define-public (set-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee u1000) err-invalid-price) ;; Max 10%
    
    (var-set platform-fee-percentage new-fee)
    (ok true)
  )
)