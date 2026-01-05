;; LeaseAI: On-Chain AI Dataset Leasing Smart Contract
;; Enables secure leasing and access control for AI datasets

;; =================================================================
;; CONSTANTS AND ERROR CODES
;; =================================================================

;; Error codes
(define-constant ERR_UNAUTHORIZED u1001)
(define-constant ERR_DATASET_NOT_FOUND u1002)
(define-constant ERR_INSUFFICIENT_PAYMENT u1003)
(define-constant ERR_ACCESS_EXPIRED u1004)
(define-constant ERR_DATASET_ALREADY_EXISTS u1005)
(define-constant ERR_INVALID_LEASE_DURATION u1006)
(define-constant ERR_INVALID_PRICE u1007)
(define-constant ERR_LEASE_NOT_FOUND u1008)
(define-constant ERR_DATASET_INACTIVE u1009)
(define-constant ERR_INVALID_OWNER u1010)

;; Platform configuration
(define-constant PLATFORM_FEE_PERCENTAGE u5) ;; 5% platform fee
(define-constant MIN_LEASE_DURATION u3600) ;; 1 hour minimum
(define-constant MAX_LEASE_DURATION u31536000) ;; 1 year maximum
(define-constant MIN_DATASET_PRICE u1000000) ;; 1 STX minimum

;; Contract owner
(define-constant CONTRACT_OWNER tx-sender)

;; =================================================================
;; DATA STRUCTURES
;; =================================================================

;; Dataset information
(define-map datasets
    { dataset-id: uint }
    {
        owner: principal,
        name: (string-ascii 128),
        description: (string-ascii 512),
        category: (string-ascii 64),
        price-per-hour: uint,
        is-active: bool,
        total-revenue: uint,
        total-leases: uint,
        created-at: uint,
        updated-at: uint,
        data-hash: (string-ascii 64),
        size-bytes: uint,
        version: uint
    }
)

;; Active leases
(define-map leases
    { dataset-id: uint, lessee: principal }
    {
        start-time: uint,
        end-time: uint,
        amount-paid: uint,
        is-active: bool,
        access-count: uint,
        created-at: uint
    }
)

;; Dataset owner revenue tracking
(define-map owner-revenues
    { owner: principal }
    {
        total-earned: uint,
        total-datasets: uint,
        last-payout: uint
    }
)

;; Platform statistics
(define-map platform-stats
    { key: (string-ascii 32) }
    { value: uint }
)

;; =================================================================
;; DATA VARIABLES
;; =================================================================

(define-data-var next-dataset-id uint u1)
(define-data-var total-platform-revenue uint u0)
(define-data-var total-active-datasets uint u0)
(define-data-var total-active-leases uint u0)

;; =================================================================
;; PRIVATE FUNCTIONS
;; =================================================================

;; Calculate platform fee from payment amount
(define-private (calculate-platform-fee (amount uint))
    (/ (* amount PLATFORM_FEE_PERCENTAGE) u100)
)

;; Calculate owner share from payment amount
(define-private (calculate-owner-share (amount uint))
    (- amount (calculate-platform-fee amount))
)

;; Get current block height as timestamp
(define-private (get-current-time)
    stacks-block-height
)

;; Validate lease duration
(define-private (is-valid-lease-duration (duration uint))
    (and 
        (>= duration MIN_LEASE_DURATION)
        (<= duration MAX_LEASE_DURATION)
    )
)

;; Check if lease is currently active
(define-private (is-lease-active (start-time uint) (end-time uint))
    (let ((current-time (get-current-time)))
        (and 
            (<= start-time current-time)
            (> end-time current-time)
        )
    )
)

;; Update platform statistics
(define-private (update-platform-stat (key (string-ascii 32)) (value uint))
    (map-set platform-stats { key: key } { value: value })
)

;; =================================================================
;; PUBLIC FUNCTIONS
;; =================================================================

;; Register a new dataset for leasing
(define-public (register-dataset 
    (name (string-ascii 128))
    (description (string-ascii 512))
    (category (string-ascii 64))
    (price-per-hour uint)
    (data-hash (string-ascii 64))
    (size-bytes uint)
)
    (let 
        (
            (dataset-id (var-get next-dataset-id))
            (current-time (get-current-time))
        )
        (asserts! (> price-per-hour u0) (err ERR_INVALID_PRICE))
        (asserts! (>= price-per-hour MIN_DATASET_PRICE) (err ERR_INVALID_PRICE))
        (asserts! (> (len name) u0) (err ERR_INVALID_PRICE))
        (asserts! (> (len description) u0) (err ERR_INVALID_PRICE))
        (asserts! (> (len data-hash) u0) (err ERR_INVALID_PRICE))
        
        
        ;; Create new dataset
        (map-set datasets
            { dataset-id: dataset-id }
            {
                owner: tx-sender,
                name: name,
                description: description,
                category: category,
                price-per-hour: price-per-hour,
                is-active: true,
                total-revenue: u0,
                total-leases: u0,
                created-at: current-time,
                updated-at: current-time,
                data-hash: data-hash,
                size-bytes: size-bytes,
                version: u1
            }
        )
        
        ;; Update owner revenue tracking
        (match (map-get? owner-revenues { owner: tx-sender })
            existing-revenue 
                (map-set owner-revenues
                    { owner: tx-sender }
                    (merge existing-revenue { total-datasets: (+ (get total-datasets existing-revenue) u1) })
                )
            (map-set owner-revenues
                { owner: tx-sender }
                {
                    total-earned: u0,
                    total-datasets: u1,
                    last-payout: current-time
                }
            )
        )
        
        ;; Update counters
        (var-set next-dataset-id (+ dataset-id u1))
        (var-set total-active-datasets (+ (var-get total-active-datasets) u1))
        
        (ok dataset-id)
    )
)

;; Lease access to a dataset
(define-public (lease-dataset (dataset-id uint) (lease-duration uint))
    (let
        (
            (current-time (get-current-time))
            (end-time (+ current-time lease-duration))
        )
        (asserts! (is-valid-lease-duration lease-duration) (err ERR_INVALID_LEASE_DURATION))
        
        (match (map-get? datasets { dataset-id: dataset-id })
            dataset-info
                (let
                    (
                        (total-cost (* (get price-per-hour dataset-info) (/ lease-duration u3600)))
                        (platform-fee (calculate-platform-fee total-cost))
                        (owner-share (calculate-owner-share total-cost))
                        (dataset-owner (get owner dataset-info))
                    )
                    (asserts! (get is-active dataset-info) (err ERR_DATASET_INACTIVE))
                    (asserts! (not (is-eq tx-sender dataset-owner)) (err ERR_UNAUTHORIZED))
                    
                    ;; Transfer payment to contract
                    (try! (stx-transfer? total-cost tx-sender (as-contract tx-sender)))
                    
                    ;; Transfer owner share to dataset owner
                    (try! (as-contract (stx-transfer? owner-share tx-sender dataset-owner)))
                    
                    ;; Update platform revenue
                    (var-set total-platform-revenue (+ (var-get total-platform-revenue) platform-fee))
                    
                    ;; Create or update lease
                    (map-set leases
                        { dataset-id: dataset-id, lessee: tx-sender }
                        {
                            start-time: current-time,
                            end-time: end-time,
                            amount-paid: total-cost,
                            is-active: true,
                            access-count: u0,
                            created-at: current-time
                        }
                    )
                    
                    ;; Update dataset statistics
                    (map-set datasets
                        { dataset-id: dataset-id }
                        (merge dataset-info 
                            {
                                total-revenue: (+ (get total-revenue dataset-info) owner-share),
                                total-leases: (+ (get total-leases dataset-info) u1),
                                updated-at: current-time
                            }
                        )
                    )
                    
                    ;; Update owner revenue
                    (match (map-get? owner-revenues { owner: dataset-owner })
                        existing-revenue
                            (map-set owner-revenues
                                { owner: dataset-owner }
                                (merge existing-revenue 
                                    { 
                                        total-earned: (+ (get total-earned existing-revenue) owner-share),
                                        last-payout: current-time
                                    }
                                )
                            )
                        false ;; This should not happen as owner revenue is created during dataset registration
                    )
                    
                    ;; Update active leases counter
                    (var-set total-active-leases (+ (var-get total-active-leases) u1))
                    
                    (ok { lease-end: end-time, amount-paid: total-cost })
                )
            (err ERR_DATASET_NOT_FOUND)
        )
    )
)

;; Verify and record access to a dataset
(define-public (verify-access (dataset-id uint))
    (match (map-get? leases { dataset-id: dataset-id, lessee: tx-sender })
        lease-info
            (let ((current-time (get-current-time)))
                (asserts! (get is-active lease-info) (err ERR_ACCESS_EXPIRED))
                (asserts! (is-lease-active (get start-time lease-info) (get end-time lease-info)) (err ERR_ACCESS_EXPIRED))
                
                ;; Update access count
                (map-set leases
                    { dataset-id: dataset-id, lessee: tx-sender }
                    (merge lease-info { access-count: (+ (get access-count lease-info) u1) })
                )
                
                (ok true)
            )
        (err ERR_LEASE_NOT_FOUND)
    )
)

;; Renew an existing lease
(define-public (renew-lease (dataset-id uint) (additional-duration uint))
    (match (map-get? leases { dataset-id: dataset-id, lessee: tx-sender })
        lease-info
            (match (map-get? datasets { dataset-id: dataset-id })
                dataset-info
                    (let
                        (
                            (current-time (get-current-time))
                            (current-end-time (get end-time lease-info))
                            (new-end-time (+ current-end-time additional-duration))
                            (total-cost (* (get price-per-hour dataset-info) (/ additional-duration u3600)))
                            (platform-fee (calculate-platform-fee total-cost))
                            (owner-share (calculate-owner-share total-cost))
                            (dataset-owner (get owner dataset-info))
                        )
                        (asserts! (is-valid-lease-duration additional-duration) (err ERR_INVALID_LEASE_DURATION))
                        (asserts! (get is-active dataset-info) (err ERR_DATASET_INACTIVE))
                        (asserts! (get is-active lease-info) (err ERR_ACCESS_EXPIRED))
                        
                        ;; Transfer payment
                        (try! (stx-transfer? total-cost tx-sender (as-contract tx-sender)))
                        (try! (as-contract (stx-transfer? owner-share tx-sender dataset-owner)))
                        
                        ;; Update platform revenue
                        (var-set total-platform-revenue (+ (var-get total-platform-revenue) platform-fee))
                        
                        ;; Update lease
                        (map-set leases
                            { dataset-id: dataset-id, lessee: tx-sender }
                            (merge lease-info 
                                {
                                    end-time: new-end-time,
                                    amount-paid: (+ (get amount-paid lease-info) total-cost)
                                }
                            )
                        )
                        
                        ;; Update dataset and owner revenue
                        (map-set datasets
                            { dataset-id: dataset-id }
                            (merge dataset-info 
                                {
                                    total-revenue: (+ (get total-revenue dataset-info) owner-share),
                                    updated-at: current-time
                                }
                            )
                        )
                        
                        (match (map-get? owner-revenues { owner: dataset-owner })
                            existing-revenue
                                (map-set owner-revenues
                                    { owner: dataset-owner }
                                    (merge existing-revenue 
                                        { 
                                            total-earned: (+ (get total-earned existing-revenue) owner-share),
                                            last-payout: current-time
                                        }
                                    )
                                )
                            false
                        )
                        
                        (ok { new-end-time: new-end-time, amount-paid: total-cost })
                    )
                (err ERR_DATASET_NOT_FOUND)
            )
        (err ERR_LEASE_NOT_FOUND)
    )
)

;; Update dataset information (owner only)
(define-public (update-dataset 
    (dataset-id uint)
    (name (string-ascii 128))
    (description (string-ascii 512))
    (price-per-hour uint)
    (is-active bool)
)
    (match (map-get? datasets { dataset-id: dataset-id })
        dataset-info
            (let ((current-time (get-current-time)))
                (asserts! (is-eq tx-sender (get owner dataset-info)) (err ERR_UNAUTHORIZED))
                (asserts! (> price-per-hour u0) (err ERR_INVALID_PRICE))
                (asserts! (> (len name) u0) (err ERR_INVALID_PRICE))
                
                (map-set datasets
                    { dataset-id: dataset-id }
                    (merge dataset-info 
                        {
                            name: name,
                            description: description,
                            price-per-hour: price-per-hour,
                            is-active: is-active,
                            updated-at: current-time,
                            version: (+ (get version dataset-info) u1)
                        }
                    )
                )
                
                (ok true)
            )
        (err ERR_DATASET_NOT_FOUND)
    )
)

;; =================================================================
;; READ-ONLY FUNCTIONS
;; =================================================================

;; Get dataset information
(define-read-only (get-dataset-info (dataset-id uint))
    (map-get? datasets { dataset-id: dataset-id })
)

;; Get lease information
(define-read-only (get-lease-info (dataset-id uint) (lessee principal))
    (map-get? leases { dataset-id: dataset-id, lessee: lessee })
)

;; Get owner revenue information
(define-read-only (get-owner-revenue (owner principal))
    (map-get? owner-revenues { owner: owner })
)

;; Check if access is currently valid
(define-read-only (is-access-valid (dataset-id uint) (lessee principal))
    (match (map-get? leases { dataset-id: dataset-id, lessee: lessee })
        lease-info
            (let ((current-time (get-current-time)))
                (and 
                    (get is-active lease-info)
                    (is-lease-active (get start-time lease-info) (get end-time lease-info))
                )
            )
        false
    )
)

;; Get platform statistics
(define-read-only (get-platform-stats)
    {
        total-revenue: (var-get total-platform-revenue),
        total-datasets: (var-get total-active-datasets),
        total-leases: (var-get total-active-leases),
        next-dataset-id: (var-get next-dataset-id)
    }
)


;; Get total number of datasets
(define-read-only (get-total-datasets)
    (- (var-get next-dataset-id) u1)
)

;; Calculate lease cost
(define-read-only (calculate-lease-cost (dataset-id uint) (lease-duration uint))
    (match (map-get? datasets { dataset-id: dataset-id })
        dataset-info
            (let ((total-cost (* (get price-per-hour dataset-info) (/ lease-duration u3600))))
                (some {
                    total-cost: total-cost,
                    platform-fee: (calculate-platform-fee total-cost),
                    owner-share: (calculate-owner-share total-cost)
                })
            )
        none
    )
)

;; title: leaseai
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

