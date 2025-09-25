;; Decentralized Domain Registry System
;; A blockchain-based domain name system with decentralized ownership and resolution services

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-domain-taken (err u103))
(define-constant err-domain-expired (err u104))
(define-constant err-insufficient-funds (err u105))
(define-constant err-invalid-name (err u106))
(define-constant err-transfer-pending (err u107))
(define-constant err-invalid-records (err u108))
(define-constant err-domain-locked (err u109))

;; Domain Status Constants
(define-constant status-active u0)
(define-constant status-expired u1)
(define-constant status-transfer-pending u2)
(define-constant status-locked u3)

;; Pricing Constants
(define-constant base-registration-fee u2000000) ;; 2 STX
(define-constant renewal-fee u1000000) ;; 1 STX
(define-constant transfer-fee u500000) ;; 0.5 STX
(define-constant premium-multiplier u5) ;; 5x for premium domains
(define-constant min-domain-length u3)
(define-constant max-domain-length u63)
(define-constant registration-period u52560) ;; 1 year in blocks (~10min blocks)
(define-constant grace-period u1440) ;; 10 days grace period
(define-constant transfer-timeout u144) ;; 24 hours for transfer acceptance

;; Data Variables
(define-data-var domain-counter uint u0)
(define-data-var total-domains-registered uint u0)
(define-data-var contract-paused bool false)
(define-data-var premium-threshold uint u5) ;; domains with 5 or fewer chars are premium

;; Data Maps
(define-map domains 
  (string-ascii 64)
  {
    owner: principal,
    registered-at: uint,
    expires-at: uint,
    status: uint,
    transfer-to: (optional principal),
    transfer-initiated-at: (optional uint),
    ipfs-hash: (optional (string-ascii 64)),
    resolver: (optional principal)
  }
)

(define-map dns-records 
  {domain: (string-ascii 64), record-type: (string-ascii 10)}
  {
    value: (string-ascii 256),
    ttl: uint,
    updated-at: uint
  }
)

(define-map domain-owners 
  principal
  {
    total-domains: uint,
    domains-list: (list 50 (string-ascii 64))
  }
)

(define-map premium-domains
  (string-ascii 64)
  {
    is-premium: bool,
    auction-end: (optional uint),
    highest-bid: uint,
    highest-bidder: (optional principal)
  }
)

(define-map subdomains
  {parent-domain: (string-ascii 64), subdomain: (string-ascii 32)}
  {
    owner: principal,
    created-at: uint,
    ipfs-hash: (optional (string-ascii 64))
  }
)

(define-map reverse-lookup
  principal
  (optional (string-ascii 64))
)

;; Private Functions

(define-private (is-contract-owner (user principal))
  (is-eq user contract-owner)
)

(define-private (is-domain-available (domain-name (string-ascii 64)))
  (is-none (map-get? domains domain-name))
)

(define-private (is-domain-expired (domain-name (string-ascii 64)))
  (match (map-get? domains domain-name)
    domain-data 
    (let (
      (expires-at (get expires-at domain-data))
      (current-block block-height)
    )
      (> current-block expires-at)
    )
    false
  )
)

(define-private (is-domain-owner (domain-name (string-ascii 64)) (user principal))
  (match (map-get? domains domain-name)
    domain-data (is-eq (get owner domain-data) user)
    false
  )
)

(define-private (calculate-registration-cost (domain-name (string-ascii 64)))
  (let (
    (domain-length (len domain-name))
    (is-premium-length (<= domain-length (var-get premium-threshold)))
    (base-cost base-registration-fee)
  )
    (if is-premium-length
      (* base-cost premium-multiplier)
      base-cost
    )
  )
)

(define-private (is-valid-domain-name (domain-name (string-ascii 64)))
  (let (
    (domain-length (len domain-name))
  )
    (and 
      (>= domain-length min-domain-length)
      (<= domain-length max-domain-length)
      ;; Additional validation could be added here for allowed characters
      true
    )
  )
)

(define-private (add-domain-to-owner (owner principal) (domain-name (string-ascii 64)))
  (let (
    (current-data (default-to {total-domains: u0, domains-list: (list)} 
                              (map-get? domain-owners owner)))
    (new-total (+ (get total-domains current-data) u1))
    (current-list (get domains-list current-data))
  )
    (map-set domain-owners owner {
      total-domains: new-total,
      domains-list: (unwrap! (as-max-len? (append current-list domain-name) u50) false)
    })
  )
)

(define-private (remove-domain-from-owner (owner principal) (domain-name (string-ascii 64)))
  (match (map-get? domain-owners owner)
    owner-data
    (let (
      (current-total (get total-domains owner-data))
      (current-list (get domains-list owner-data))
    )
      (if (> current-total u0)
        (begin
          (map-set domain-owners owner {
            total-domains: (- current-total u1),
            domains-list: current-list ;; Simplified for now - full implementation would need custom filter
          })
          true
        )
        true
      )
    )
    false
  )
)

;; Read-Only Functions

(define-read-only (get-domain-info (domain-name (string-ascii 64)))
  (ok (map-get? domains domain-name))
)

(define-read-only (get-domain-owner (domain-name (string-ascii 64)))
  (match (map-get? domains domain-name)
    domain-data (ok (some (get owner domain-data)))
    (ok none)
  )
)

(define-read-only (get-dns-record (domain-name (string-ascii 64)) (record-type (string-ascii 10)))
  (ok (map-get? dns-records {domain: domain-name, record-type: record-type}))
)

(define-read-only (get-domains-by-owner (owner principal))
  (ok (map-get? domain-owners owner))
)

(define-read-only (is-domain-available-check (domain-name (string-ascii 64)))
  (ok (and 
    (is-domain-available domain-name)
    (not (is-domain-expired domain-name))
  ))
)

(define-read-only (get-registration-cost (domain-name (string-ascii 64)))
  (ok (calculate-registration-cost domain-name))
)

(define-read-only (get-contract-stats)
  (ok {
    total-domains: (var-get total-domains-registered),
    domain-counter: (var-get domain-counter),
    contract-paused: (var-get contract-paused),
    premium-threshold: (var-get premium-threshold)
  })
)

(define-read-only (resolve-domain (domain-name (string-ascii 64)))
  (match (map-get? domains domain-name)
    domain-data
    (if (and 
          (is-eq (get status domain-data) status-active)
          (> (get expires-at domain-data) block-height)
        )
      (ok {
        owner: (get owner domain-data),
        ipfs-hash: (get ipfs-hash domain-data),
        resolver: (get resolver domain-data)
      })
      (err err-domain-expired)
    )
    (err err-not-found)
  )
)

(define-read-only (reverse-resolve (address principal))
  (ok (map-get? reverse-lookup address))
)

;; Public Functions

(define-public (register-domain 
  (domain-name (string-ascii 64)) 
  (ipfs-hash (optional (string-ascii 64)))
)
  (let (
    (registration-cost (calculate-registration-cost domain-name))
    (expires-at (+ block-height registration-period))
  )
    (asserts! (not (var-get contract-paused)) (err u110))
    (asserts! (is-valid-domain-name domain-name) err-invalid-name)
    (asserts! (is-domain-available domain-name) err-domain-taken)
    
    (try! (stx-transfer? registration-cost tx-sender (as-contract tx-sender)))
    
    (map-set domains domain-name {
      owner: tx-sender,
      registered-at: block-height,
      expires-at: expires-at,
      status: status-active,
      transfer-to: none,
      transfer-initiated-at: none,
      ipfs-hash: ipfs-hash,
      resolver: none
    })
    
    (add-domain-to-owner tx-sender domain-name)
    (var-set total-domains-registered (+ (var-get total-domains-registered) u1))
    (var-set domain-counter (+ (var-get domain-counter) u1))
    
    (ok domain-name)
  )
)

(define-public (renew-domain (domain-name (string-ascii 64)))
  (let (
    (domain-data (unwrap! (map-get? domains domain-name) err-not-found))
    (current-owner (get owner domain-data))
    (current-expires (get expires-at domain-data))
    (new-expires (+ current-expires registration-period))
  )
    (asserts! (is-eq tx-sender current-owner) err-unauthorized)
    (asserts! (not (var-get contract-paused)) (err u110))
    
    (try! (stx-transfer? renewal-fee tx-sender (as-contract tx-sender)))
    
    (map-set domains domain-name 
      (merge domain-data {
        expires-at: new-expires,
        status: status-active
      })
    )
    
    (ok new-expires)
  )
)

(define-public (set-dns-record 
  (domain-name (string-ascii 64)) 
  (record-type (string-ascii 10)) 
  (value (string-ascii 256))
  (ttl uint)
)
  (begin
    (asserts! (is-domain-owner domain-name tx-sender) err-unauthorized)
    (asserts! (not (is-domain-expired domain-name)) err-domain-expired)
    
    (map-set dns-records 
      {domain: domain-name, record-type: record-type}
      {
        value: value,
        ttl: ttl,
        updated-at: block-height
      }
    )
    
    (ok true)
  )
)

(define-public (initiate-transfer (domain-name (string-ascii 64)) (new-owner principal))
  (let (
    (domain-data (unwrap! (map-get? domains domain-name) err-not-found))
  )
    (asserts! (is-domain-owner domain-name tx-sender) err-unauthorized)
    (asserts! (not (is-domain-expired domain-name)) err-domain-expired)
    (asserts! (is-eq (get status domain-data) status-active) err-transfer-pending)
    
    (try! (stx-transfer? transfer-fee tx-sender (as-contract tx-sender)))
    
    (map-set domains domain-name 
      (merge domain-data {
        status: status-transfer-pending,
        transfer-to: (some new-owner),
        transfer-initiated-at: (some block-height)
      })
    )
    
    (ok true)
  )
)

(define-public (accept-transfer (domain-name (string-ascii 64)))
  (let (
    (domain-data (unwrap! (map-get? domains domain-name) err-not-found))
    (transfer-to (unwrap! (get transfer-to domain-data) err-not-found))
    (transfer-initiated (unwrap! (get transfer-initiated-at domain-data) err-not-found))
    (current-owner (get owner domain-data))
  )
    (asserts! (is-eq tx-sender transfer-to) err-unauthorized)
    (asserts! (is-eq (get status domain-data) status-transfer-pending) err-not-found)
    (asserts! (<= (- block-height transfer-initiated) transfer-timeout) (err u111))
    
    (remove-domain-from-owner current-owner domain-name)
    (add-domain-to-owner tx-sender domain-name)
    
    (map-set domains domain-name 
      (merge domain-data {
        owner: tx-sender,
        status: status-active,
        transfer-to: none,
        transfer-initiated-at: none
      })
    )
    
    ;; Update reverse lookup if it was set for the previous owner
    (match (map-get? reverse-lookup current-owner)
      current-reverse-domain
      (if (is-eq current-reverse-domain (some domain-name))
        (map-delete reverse-lookup current-owner)
        true
      )
      true
    )
    
    (ok true)
  )
)

(define-public (cancel-transfer (domain-name (string-ascii 64)))
  (let (
    (domain-data (unwrap! (map-get? domains domain-name) err-not-found))
  )
    (asserts! (is-domain-owner domain-name tx-sender) err-unauthorized)
    (asserts! (is-eq (get status domain-data) status-transfer-pending) err-not-found)
    
    (map-set domains domain-name 
      (merge domain-data {
        status: status-active,
        transfer-to: none,
        transfer-initiated-at: none
      })
    )
    
    (ok true)
  )
)

(define-public (set-reverse-lookup (domain-name (string-ascii 64)))
  (begin
    (asserts! (is-domain-owner domain-name tx-sender) err-unauthorized)
    (asserts! (not (is-domain-expired domain-name)) err-domain-expired)
    
    (map-set reverse-lookup tx-sender (some domain-name))
    
    (ok true)
  )
)

(define-public (create-subdomain 
  (parent-domain (string-ascii 64)) 
  (subdomain-name (string-ascii 32))
  (subdomain-owner principal)
  (ipfs-hash (optional (string-ascii 64)))
)
  (begin
    (asserts! (is-domain-owner parent-domain tx-sender) err-unauthorized)
    (asserts! (not (is-domain-expired parent-domain)) err-domain-expired)
    
    (map-set subdomains 
      {parent-domain: parent-domain, subdomain: subdomain-name}
      {
        owner: subdomain-owner,
        created-at: block-height,
        ipfs-hash: ipfs-hash
      }
    )
    
    (ok true)
  )
)

;; Admin Functions

(define-public (pause-contract)
  (begin
    (asserts! (is-contract-owner tx-sender) err-owner-only)
    (var-set contract-paused true)
    (ok true)
  )
)

(define-public (unpause-contract)
  (begin
    (asserts! (is-contract-owner tx-sender) err-owner-only)
    (var-set contract-paused false)
    (ok true)
  )
)

(define-public (update-premium-threshold (new-threshold uint))
  (begin
    (asserts! (is-contract-owner tx-sender) err-owner-only)
    (asserts! (and (>= new-threshold u1) (<= new-threshold u10)) (err u112))
    (var-set premium-threshold new-threshold)
    (ok true)
  )
)

(define-public (emergency-domain-unlock (domain-name (string-ascii 64)))
  (let (
    (domain-data (unwrap! (map-get? domains domain-name) err-not-found))
  )
    (asserts! (is-contract-owner tx-sender) err-owner-only)
    
    (map-set domains domain-name 
      (merge domain-data {
        status: status-active,
        transfer-to: none,
        transfer-initiated-at: none
      })
    )
    
    (ok true)
  )
)
