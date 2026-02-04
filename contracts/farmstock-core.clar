;; FarmStock Core - Agricultural Commodity Token System
;; A comprehensive smart contract for tokenizing agricultural commodities
;; Supports grain, cocoa, and other agricultural reserves with quality tracking

;; ============================================
;; CONSTANTS AND ERROR CODES
;; ============================================

(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u1))
(define-constant ERR_INSUFFICIENT_BALANCE (err u2))
(define-constant ERR_INVALID_COMMODITY (err u3))
(define-constant ERR_INVALID_AMOUNT (err u4))
(define-constant ERR_STORAGE_NOT_FOUND (err u5))
(define-constant ERR_COMMODITY_NOT_FOUND (err u6))
(define-constant ERR_INVALID_QUALITY_GRADE (err u7))
(define-constant ERR_TRANSFER_FAILED (err u8))
(define-constant ERR_ALREADY_EXISTS (err u9))
(define-constant ERR_RESERVE_VERIFICATION_FAILED (err u10))

;; Commodity types
(define-constant COMMODITY_GRAIN u1)
(define-constant COMMODITY_COCOA u2)
(define-constant COMMODITY_COFFEE u3)
(define-constant COMMODITY_RICE u4)
(define-constant COMMODITY_WHEAT u5)
(define-constant COMMODITY_CORN u6)

;; Quality grades (1-10 scale, 10 being highest quality)
(define-constant MIN_QUALITY_GRADE u1)
(define-constant MAX_QUALITY_GRADE u10)

;; Maximum amounts for safety
(define-constant MAX_COMMODITY_AMOUNT u1000000) ;; 1 million units

;; ============================================
;; DATA STRUCTURES
;; ============================================

;; Storage facilities registry
(define-map storage-facilities
    { facility-id: uint }
    {
        name: (string-ascii 100),
        location: (string-ascii 200),
        operator: principal,
        capacity: uint,
        certified: bool,
        registration-block: uint
    }
)

;; Commodity tokens with detailed metadata
(define-map commodity-tokens
    { token-id: uint }
    {
        commodity-type: uint,
        quantity: uint,
        quality-grade: uint,
        origin: (string-ascii 100),
        harvest-date: uint,
        storage-facility: uint,
        owner: principal,
        created-at: uint,
        last-updated: uint,
        verified: bool
    }
)

;; User commodity balances by type
(define-map user-balances
    { owner: principal, commodity-type: uint }
    { balance: uint }
)

;; Physical reserve backing for tokens
(define-map commodity-reserves
    { commodity-type: uint, storage-facility: uint }
    {
        total-physical: uint,
        total-tokenized: uint,
        last-audit-block: uint,
        auditor: (optional principal)
    }
)

;; Quality certifications
(define-map quality-certifications
    { cert-id: uint }
    {
        token-id: uint,
        grader: principal,
        grade-assigned: uint,
        certification-date: uint,
        notes: (string-ascii 200)
    }
)

;; Transfer history for audit trail
(define-map transfer-history
    { transfer-id: uint }
    {
        token-id: uint,
        from: principal,
        to: principal,
        amount: uint,
        timestamp: uint,
        reason: (string-ascii 100)
    }
)

;; ============================================
;; DATA VARIABLES
;; ============================================

(define-data-var next-token-id uint u1)
(define-data-var next-facility-id uint u1)
(define-data-var next-cert-id uint u1)
(define-data-var next-transfer-id uint u1)
(define-data-var contract-paused bool false)

;; Authorized graders for quality certification
(define-map authorized-graders principal bool)

;; Commodity price tracking (price per unit in micro-STX)
(define-map commodity-prices
    { commodity-type: uint }
    { price: uint, last-updated: uint }
)

;; ============================================
;; PRIVATE HELPER FUNCTIONS
;; ============================================

(define-private (is-valid-commodity-type (commodity-type uint))
    (and (>= commodity-type u1) (<= commodity-type u6))
)

(define-private (is-valid-quality-grade (grade uint))
    (and (>= grade MIN_QUALITY_GRADE) (<= grade MAX_QUALITY_GRADE))
)

(define-private (is-valid-amount (amount uint))
    (and (> amount u0) (<= amount MAX_COMMODITY_AMOUNT))
)

(define-private (get-user-balance (owner principal) (commodity-type uint))
    (default-to u0 (get balance (map-get? user-balances {owner: owner, commodity-type: commodity-type})))
)

(define-private (update-user-balance (owner principal) (commodity-type uint) (new-balance uint))
    (map-set user-balances {owner: owner, commodity-type: commodity-type} {balance: new-balance})
)

(define-private (increment-counter (var-name (string-ascii 20)))
    (if (is-eq var-name "token")
        (let ((current-id (var-get next-token-id)))
            (begin
                (var-set next-token-id (+ current-id u1))
                current-id))
        (if (is-eq var-name "facility")
            (let ((current-id (var-get next-facility-id)))
                (begin
                    (var-set next-facility-id (+ current-id u1))
                    current-id))
            (if (is-eq var-name "cert")
                (let ((current-id (var-get next-cert-id)))
                    (begin
                        (var-set next-cert-id (+ current-id u1))
                        current-id))
                (let ((current-id (var-get next-transfer-id)))
                    (begin
                        (var-set next-transfer-id (+ current-id u1))
                        current-id)))))
)

;; ============================================
;; STORAGE FACILITY MANAGEMENT
;; ============================================

(define-public (register-storage-facility (name (string-ascii 100)) (location (string-ascii 200)) (capacity uint))
    (let ((facility-id (increment-counter "facility")))
        (begin
            (asserts! (> capacity u0) ERR_INVALID_AMOUNT)
            (map-set storage-facilities
                {facility-id: facility-id}
                {
                    name: name,
                    location: location,
                    operator: tx-sender,
                    capacity: capacity,
                    certified: false,
                    registration-block: stacks-block-height
                })
            (ok facility-id))))

(define-public (certify-storage-facility (facility-id uint))
    (let ((facility (unwrap! (map-get? storage-facilities {facility-id: facility-id}) ERR_STORAGE_NOT_FOUND)))
        (begin
            (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
            (map-set storage-facilities
                {facility-id: facility-id}
                (merge facility {certified: true}))
            (ok true))))

;; ============================================
;; COMMODITY TOKENIZATION
;; ============================================

(define-public (mint-commodity-token 
    (commodity-type uint) 
    (quantity uint) 
    (quality-grade uint)
    (origin (string-ascii 100))
    (harvest-date uint)
    (storage-facility uint))
    (let 
        (
            (token-id (increment-counter "token"))
            (facility (unwrap! (map-get? storage-facilities {facility-id: storage-facility}) ERR_STORAGE_NOT_FOUND))
        )
        (begin
            (asserts! (not (var-get contract-paused)) ERR_UNAUTHORIZED)
            (asserts! (is-valid-commodity-type commodity-type) ERR_INVALID_COMMODITY)
            (asserts! (is-valid-amount quantity) ERR_INVALID_AMOUNT)
            (asserts! (is-valid-quality-grade quality-grade) ERR_INVALID_QUALITY_GRADE)
            (asserts! (get certified facility) ERR_STORAGE_NOT_FOUND)
            
            ;; Check if physical reserves support this tokenization
            (let ((current-reserves (default-to {total-physical: u0, total-tokenized: u0, last-audit-block: u0, auditor: none}
                                                (map-get? commodity-reserves {commodity-type: commodity-type, storage-facility: storage-facility}))))
                (begin
                    (asserts! (>= (get total-physical current-reserves) (+ (get total-tokenized current-reserves) quantity)) ERR_RESERVE_VERIFICATION_FAILED)
                    
                    ;; Create the commodity token
                    (map-set commodity-tokens
                        {token-id: token-id}
                        {
                            commodity-type: commodity-type,
                            quantity: quantity,
                            quality-grade: quality-grade,
                            origin: origin,
                            harvest-date: harvest-date,
                            storage-facility: storage-facility,
                            owner: tx-sender,
                            created-at: stacks-block-height,
                            last-updated: stacks-block-height,
                            verified: false
                        })
                    
                    ;; Update user balance
                    (let ((current-balance (get-user-balance tx-sender commodity-type)))
                        (update-user-balance tx-sender commodity-type (+ current-balance quantity)))
                    
                    ;; Update reserve tracking
                    (map-set commodity-reserves
                        {commodity-type: commodity-type, storage-facility: storage-facility}
                        (merge current-reserves {total-tokenized: (+ (get total-tokenized current-reserves) quantity)}))
                    
                    (ok token-id))))))

;; ============================================
;; TRANSFER FUNCTIONS
;; ============================================

(define-public (transfer-commodity-token (token-id uint) (recipient principal) (amount uint))
    (let 
        (
            (token (unwrap! (map-get? commodity-tokens {token-id: token-id}) ERR_COMMODITY_NOT_FOUND))
            (sender-balance (get-user-balance tx-sender (get commodity-type token)))
            (transfer-id (increment-counter "transfer"))
        )
        (begin
            (asserts! (not (var-get contract-paused)) ERR_UNAUTHORIZED)
            (asserts! (is-eq tx-sender (get owner token)) ERR_UNAUTHORIZED)
            (asserts! (>= sender-balance amount) ERR_INSUFFICIENT_BALANCE)
            (asserts! (is-valid-amount amount) ERR_INVALID_AMOUNT)
            (asserts! (<= amount (get quantity token)) ERR_INVALID_AMOUNT)
            
            ;; Update balances
            (let ((recipient-balance (get-user-balance recipient (get commodity-type token))))
                (begin
                    (update-user-balance tx-sender (get commodity-type token) (- sender-balance amount))
                    (update-user-balance recipient (get commodity-type token) (+ recipient-balance amount))
                    
                    ;; Update token ownership if full amount transferred
                    (if (is-eq amount (get quantity token))
                        (map-set commodity-tokens
                            {token-id: token-id}
                            (merge token {owner: recipient, last-updated: stacks-block-height}))
                        ;; For partial transfers, create a new token for recipient
                        (let ((new-token-id (increment-counter "token")))
                            (begin
                                (map-set commodity-tokens
                                    {token-id: new-token-id}
                                    (merge token {
                                        quantity: amount,
                                        owner: recipient,
                                        created-at: stacks-block-height,
                                        last-updated: stacks-block-height
                                    }))
                                ;; Update original token
                                (map-set commodity-tokens
                                    {token-id: token-id}
                                    (merge token {
                                        quantity: (- (get quantity token) amount),
                                        last-updated: stacks-block-height
                                    })))))
                    
                    ;; Record transfer
                    (map-set transfer-history
                        {transfer-id: transfer-id}
                        {
                            token-id: token-id,
                            from: tx-sender,
                            to: recipient,
                            amount: amount,
                            timestamp: stacks-block-height,
                            reason: "standard_transfer"
                        })
                    
                    (ok transfer-id))))))

;; ============================================
;; QUALITY CERTIFICATION
;; ============================================

(define-public (authorize-grader (grader principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (map-set authorized-graders grader true)
        (ok true)))

(define-public (revoke-grader-authorization (grader principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (map-delete authorized-graders grader)
        (ok true)))

(define-public (certify-commodity-quality 
    (token-id uint) 
    (quality-grade uint) 
    (notes (string-ascii 200)))
    (let 
        (
            (token (unwrap! (map-get? commodity-tokens {token-id: token-id}) ERR_COMMODITY_NOT_FOUND))
            (cert-id (increment-counter "cert"))
        )
        (begin
            (asserts! (default-to false (map-get? authorized-graders tx-sender)) ERR_UNAUTHORIZED)
            (asserts! (is-valid-quality-grade quality-grade) ERR_INVALID_QUALITY_GRADE)
            
            ;; Create quality certification
            (map-set quality-certifications
                {cert-id: cert-id}
                {
                    token-id: token-id,
                    grader: tx-sender,
                    grade-assigned: quality-grade,
                    certification-date: stacks-block-height,
                    notes: notes
                })
            
            ;; Update token with new quality grade and verification status
            (map-set commodity-tokens
                {token-id: token-id}
                (merge token {
                    quality-grade: quality-grade,
                    verified: true,
                    last-updated: stacks-block-height
                }))
            
            (ok cert-id))))

;; ============================================
;; RESERVE MANAGEMENT
;; ============================================

(define-public (update-physical-reserves 
    (commodity-type uint) 
    (storage-facility uint) 
    (physical-amount uint) 
    (auditor principal))
    (let ((facility (unwrap! (map-get? storage-facilities {facility-id: storage-facility}) ERR_STORAGE_NOT_FOUND)))
        (begin
            (asserts! (is-eq tx-sender (get operator facility)) ERR_UNAUTHORIZED)
            (asserts! (is-valid-commodity-type commodity-type) ERR_INVALID_COMMODITY)
            (asserts! (is-valid-amount physical-amount) ERR_INVALID_AMOUNT)
            
            (let ((current-reserves (default-to {total-physical: u0, total-tokenized: u0, last-audit-block: u0, auditor: none}
                                                (map-get? commodity-reserves {commodity-type: commodity-type, storage-facility: storage-facility}))))
                (begin
                    (map-set commodity-reserves
                        {commodity-type: commodity-type, storage-facility: storage-facility}
                        {
                            total-physical: physical-amount,
                            total-tokenized: (get total-tokenized current-reserves),
                            last-audit-block: stacks-block-height,
                            auditor: (some auditor)
                        })
                    (ok true))))))

;; ============================================
;; PRICE MANAGEMENT
;; ============================================

(define-public (update-commodity-price (commodity-type uint) (price uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (is-valid-commodity-type commodity-type) ERR_INVALID_COMMODITY)
        (asserts! (> price u0) ERR_INVALID_AMOUNT)
        
        (map-set commodity-prices
            {commodity-type: commodity-type}
            {price: price, last-updated: stacks-block-height})
        (ok true)))

;; ============================================
;; ADMIN FUNCTIONS
;; ============================================

(define-public (pause-contract)
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (var-set contract-paused true)
        (ok true)))

(define-public (unpause-contract)
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (var-set contract-paused false)
        (ok true)))

;; ============================================
;; READ-ONLY FUNCTIONS
;; ============================================

(define-read-only (get-commodity-token (token-id uint))
    (map-get? commodity-tokens {token-id: token-id}))

(define-read-only (get-user-commodity-balance (owner principal) (commodity-type uint))
    (get-user-balance owner commodity-type))

(define-read-only (get-storage-facility (facility-id uint))
    (map-get? storage-facilities {facility-id: facility-id}))

(define-read-only (get-commodity-reserves (commodity-type uint) (storage-facility uint))
    (map-get? commodity-reserves {commodity-type: commodity-type, storage-facility: storage-facility}))

(define-read-only (get-quality-certification (cert-id uint))
    (map-get? quality-certifications {cert-id: cert-id}))

(define-read-only (get-transfer-record (transfer-id uint))
    (map-get? transfer-history {transfer-id: transfer-id}))

(define-read-only (get-commodity-price (commodity-type uint))
    (map-get? commodity-prices {commodity-type: commodity-type}))

(define-read-only (is-grader-authorized (grader principal))
    (default-to false (map-get? authorized-graders grader)))

(define-read-only (is-contract-paused)
    (var-get contract-paused))

(define-read-only (get-next-token-id)
    (var-get next-token-id))

