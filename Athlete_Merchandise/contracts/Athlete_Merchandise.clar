;; Athlete Image Rights & Merchandise Smart Contract
;; Manages licensing, royalties, and merchandise sales for athlete image rights

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-price (err u104))
(define-constant err-insufficient-payment (err u105))
(define-constant err-license-expired (err u106))
(define-constant err-transfer-failed (err u107))
(define-constant err-invalid-royalty (err u108))

;; Data Variables
(define-data-var license-id-nonce uint u0)
(define-data-var merchandise-id-nonce uint u0)
(define-data-var sale-id-nonce uint u0)

;; Data Maps

;; Athlete Registry
(define-map athletes
    principal
    {
        name: (string-ascii 100),
        verified: bool,
        royalty-percentage: uint,  ;; percentage * 100 (e.g., 1500 = 15%)
        total-earnings: uint,
        active: bool
    }
)
;; Image Rights Licenses
(define-map licenses
    uint
    {
        athlete: principal,
        licensee: principal,
        license-type: (string-ascii 50),  ;; "merchandise", "advertising", "digital", etc.
        price: uint,
        duration-days: uint,
        issued-at: uint,  ;; timestamp approximation using nonce
        expires-at: uint,
        active: bool,
        terms: (string-ascii 500)
    }
)
;; Merchandise Items
(define-map merchandise
    uint
    {
        athlete: principal,
        item-name: (string-ascii 100),
        description: (string-ascii 500),
        price: uint,
        inventory: uint,
        total-sold: uint,
        active: bool,
        image-uri: (string-ascii 256)
    }
)

;; Sales Records
(define-map sales
    uint
    {
        merchandise-id: uint,
        buyer: principal,
        athlete: principal,
        sale-price: uint,
        royalty-paid: uint,
        timestamp: uint
    }
)

;; Licensee tracking (principal -> list of license IDs they hold)
(define-map licensee-licenses
    principal
    (list 100 uint)
)

;; Athlete merchandise tracking (principal -> list of merchandise IDs)
(define-map athlete-merchandise
    principal
    (list 100 uint)
)

;; Read-only functions

(define-read-only (get-athlete (athlete principal))
    (map-get? athletes athlete)
)

(define-read-only (get-license (license-id uint))
    (map-get? licenses license-id)
)

(define-read-only (get-merchandise (merch-id uint))
    (map-get? merchandise merch-id)
)

(define-read-only (get-sale (sale-id uint))
    (map-get? sales sale-id)
)

(define-read-only (get-licensee-licenses (licensee principal))
    (default-to (list) (map-get? licensee-licenses licensee))
)

(define-read-only (get-athlete-merchandise (athlete principal))
    (default-to (list) (map-get? athlete-merchandise athlete))
)

(define-read-only (is-license-valid (license-id uint))
    (match (map-get? licenses license-id)
        license-data (and 
            (get active license-data)
            (<= (var-get license-id-nonce) (get expires-at license-data))
        )
        false
    )
)

;; Public functions

;; Register as an athlete
(define-public (register-athlete (name (string-ascii 100)) (royalty-percentage uint))
    (begin
        (asserts! (is-none (map-get? athletes tx-sender)) err-already-exists)
        (asserts! (<= royalty-percentage u5000) err-invalid-royalty)  ;; max 50%
        (ok (map-set athletes tx-sender {
            name: name,
            verified: false,
            royalty-percentage: royalty-percentage,
            total-earnings: u0,
            active: true
        }))
    )
)

;; Verify athlete (owner only)
(define-public (verify-athlete (athlete principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (match (map-get? athletes athlete)
            athlete-data (ok (map-set athletes athlete 
                (merge athlete-data { verified: true })
            ))
            err-not-found
        )
    )
)

;; Update royalty percentage
(define-public (update-royalty (new-percentage uint))
    (begin
        (asserts! (<= new-percentage u5000) err-invalid-royalty)
        (match (map-get? athletes tx-sender)
            athlete-data (ok (map-set athletes tx-sender 
                (merge athlete-data { royalty-percentage: new-percentage })
            ))
            err-not-found
        )
    )
)

;; Issue image rights license
(define-public (issue-license 
    (licensee principal)
    (license-type (string-ascii 50))
    (price uint)
    (duration-days uint)
    (terms (string-ascii 500))
)
    (let
        (
            (license-id (+ (var-get license-id-nonce) u1))
            (current-time (var-get license-id-nonce))
            (expiry-time (+ current-time duration-days))
        )
        (match (map-get? athletes tx-sender)
            athlete-data 
            (begin
                (asserts! (get verified athlete-data) err-unauthorized)
                (asserts! (> price u0) err-invalid-price)
                
                ;; Create license
                (map-set licenses license-id {
                    athlete: tx-sender,
                    licensee: licensee,
                    license-type: license-type,
                    price: price,
                    duration-days: duration-days,
                    issued-at: current-time,
                    expires-at: expiry-time,
                    active: true,
                    terms: terms
                })
                
                ;; Update licensee's license list
                (map-set licensee-licenses licensee 
                    (unwrap-panic (as-max-len? 
                        (append (get-licensee-licenses licensee) license-id) 
                        u100
                    ))
                )
                
                ;; Increment nonce
                (var-set license-id-nonce license-id)
                (ok license-id)
            )
            err-not-found
        )
    )
)

;; Purchase license
(define-public (purchase-license (license-id uint))
    (match (map-get? licenses license-id)
        license-data
        (begin
            (asserts! (is-eq tx-sender (get licensee license-data)) err-unauthorized)
            (asserts! (get active license-data) err-license-expired)
            
            ;; Transfer payment to athlete
            (try! (stx-transfer? (get price license-data) tx-sender (get athlete license-data)))
            
            ;; Update athlete earnings
            (match (map-get? athletes (get athlete license-data))
                athlete-data
                (begin
                    (map-set athletes (get athlete license-data)
                        (merge athlete-data { 
                            total-earnings: (+ (get total-earnings athlete-data) (get price license-data))
                        })
                    )
                    (ok true)
                )
                err-not-found
            )
        )
        err-not-found
    )
)

;; Create merchandise item
(define-public (create-merchandise
    (item-name (string-ascii 100))
    (description (string-ascii 500))
    (price uint)
    (inventory uint)
    (image-uri (string-ascii 256))
)
    (let
        (
            (merch-id (+ (var-get merchandise-id-nonce) u1))
        )
        (match (map-get? athletes tx-sender)
            athlete-data
            (begin
                (asserts! (get verified athlete-data) err-unauthorized)
                (asserts! (> price u0) err-invalid-price)
                
                ;; Create merchandise
                (map-set merchandise merch-id {
                    athlete: tx-sender,
                    item-name: item-name,
                    description: description,
                    price: price,
                    inventory: inventory,
                    total-sold: u0,
                    active: true,
                    image-uri: image-uri
                })
                
                ;; Update athlete's merchandise list
                (map-set athlete-merchandise tx-sender
                    (unwrap-panic (as-max-len? 
                        (append (get-athlete-merchandise tx-sender) merch-id) 
                        u100
                    ))
                )
                
                (var-set merchandise-id-nonce merch-id)
                (ok merch-id)
            )
            err-not-found
        )
    )
)

;; Update merchandise inventory
(define-public (update-inventory (merch-id uint) (new-inventory uint))
    (match (map-get? merchandise merch-id)
        merch-data
        (begin
            (asserts! (is-eq tx-sender (get athlete merch-data)) err-unauthorized)
            (ok (map-set merchandise merch-id
                (merge merch-data { inventory: new-inventory })
            ))
        )
        err-not-found
    )
)

;; Purchase merchandise
(define-public (purchase-merchandise (merch-id uint) (quantity uint))
    (match (map-get? merchandise merch-id)
        merch-data
        (let
            (
                (total-price (* (get price merch-data) quantity))
                (athlete (get athlete merch-data))
                (sale-id (+ (var-get sale-id-nonce) u1))
            )
            (asserts! (get active merch-data) err-not-found)
            (asserts! (>= (get inventory merch-data) quantity) err-insufficient-payment)
            
            ;; Get athlete royalty percentage
            (match (map-get? athletes athlete)
                athlete-data
                (let
                    (
                        (royalty-amount (/ (* total-price (get royalty-percentage athlete-data)) u10000))
                        (net-amount (- total-price royalty-amount))
                    )
                    
                    ;; Transfer payment to athlete
                    (try! (stx-transfer? total-price tx-sender athlete))
                    
                    ;; Update merchandise inventory and sales
                    (map-set merchandise merch-id
                        (merge merch-data {
                            inventory: (- (get inventory merch-data) quantity),
                            total-sold: (+ (get total-sold merch-data) quantity)
                        })
                    )
                    
                    ;; Update athlete earnings
                    (map-set athletes athlete
                        (merge athlete-data {
                            total-earnings: (+ (get total-earnings athlete-data) total-price)
                        })
                    )
                    
                    ;; Record sale
                    (map-set sales sale-id {
                        merchandise-id: merch-id,
                        buyer: tx-sender,
                        athlete: athlete,
                        sale-price: total-price,
                        royalty-paid: royalty-amount,
                        timestamp: (var-get sale-id-nonce)
                    })
                    
                    (var-set sale-id-nonce sale-id)
                    (ok sale-id)
                )
                err-not-found
            )
        )
        err-not-found
    )
)

;; Deactivate merchandise
(define-public (deactivate-merchandise (merch-id uint))
    (match (map-get? merchandise merch-id)
        merch-data
        (begin
            (asserts! (is-eq tx-sender (get athlete merch-data)) err-unauthorized)
            (ok (map-set merchandise merch-id
                (merge merch-data { active: false })
            ))
        )
        err-not-found
    )
)

;; Revoke license (athlete only)
(define-public (revoke-license (license-id uint))
    (match (map-get? licenses license-id)
        license-data
        (begin
            (asserts! (is-eq tx-sender (get athlete license-data)) err-unauthorized)
            (ok (map-set licenses license-id
                (merge license-data { active: false })
            ))
        )
        err-not-found
    )
)