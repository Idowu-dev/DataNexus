;; DataNexus Framework - Decentralized Database Smart Contract
;; Contract: storage-registry
;; Purpose: Provide decentralized data storage with schema management,
;; indexing, querying capabilities, and access control mechanisms

;; Contract owner and database administrator
(define-constant DB-ADMIN tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-SCHEMA-NOT-FOUND (err u101))
(define-constant ERR-RECORD-NOT-FOUND (err u102))
(define-constant ERR-INVALID-SCHEMA (err u103))
(define-constant ERR-PERMISSION-DENIED (err u104))
(define-constant ERR-STORAGE-LIMIT-EXCEEDED (err u105))
(define-constant ERR-INVALID-QUERY (err u106))

;; Database configuration constants
(define-constant MAX-SCHEMA-SIZE u1000)
(define-constant MAX-RECORD-SIZE u5000)
(define-constant STORAGE-FEE u100000) ;; 0.1 STX per record
(define-constant MAX-RECORDS-PER-SCHEMA u10000)

;; Schema definitions and metadata
(define-map database-schemas
  { schema-id: uint }
  {
    creator: principal,
    schema-name: (string-ascii 100),
    schema-definition: (string-ascii 1000),
    field-count: uint,
    is-public: bool,
    created-at: uint,
    record-count: uint,
    storage-used: uint
  }
)

;; Data records with versioning
(define-map data-records
  { schema-id: uint, record-id: uint }
  {
    owner: principal,
    data-hash: (string-ascii 64),
    data-content: (string-ascii 5000),
    version: uint,
    created-at: uint,
    updated-at: uint,
    access-level: uint,
    tags: (string-ascii 200)
  }
)

;; Index for efficient querying
(define-map data-indexes
  { schema-id: uint, field-name: (string-ascii 50), field-value: (string-ascii 100) }
  { record-ids: (list 100 uint), count: uint }
)

;; Access control permissions
(define-map access-permissions
  { schema-id: uint, user: principal }
  { can-read: bool, can-write: bool, can-admin: bool, granted-by: principal, granted-at: uint }
)

;; Query result caching
(define-map query-cache
  { cache-key: (string-ascii 128) }
  { result-hash: (string-ascii 64), expiry-block: uint, access-count: uint }
)

;; Storage provider network
(define-map storage-providers
  { provider: principal }
  { 
    is-active: bool, 
    storage-capacity: uint, 
    storage-used: uint, 
    reputation: uint,
    fee-rate: uint 
  }
)

;; Contract state variables
(define-data-var next-schema-id uint u1)
(define-data-var next-record-id uint u1)
(define-data-var total-storage-used uint u0)
(define-data-var total-records uint u0)

;; Helper function to validate schema definition format
(define-private (validate-schema-definition (definition (string-ascii 1000)))
  (let ((def-len (len definition)))
    (and (> def-len u0) (<= def-len MAX-SCHEMA-SIZE))))

;; Helper function to validate record data format
(define-private (validate-record-data (data (string-ascii 5000)))
  (let ((data-len (len data)))
    (and (> data-len u0) (<= data-len MAX-RECORD-SIZE))))

;; Helper function to check user permissions
(define-private (has-permission (schema-id uint) (user principal) (permission-type (string-ascii 10)))
  (let ((permissions (map-get? access-permissions { schema-id: schema-id, user: user })))
    (match permissions
      perms
        (if (is-eq permission-type "read")
          (get can-read perms)
          (if (is-eq permission-type "write")
            (get can-write perms)
            (get can-admin perms)))
      false)))

;; Create new database schema
(define-public (create-schema (schema-name (string-ascii 100)) (schema-definition (string-ascii 1000)) (field-count uint) (is-public bool))
  (let ((schema-id (var-get next-schema-id)))
    ;; Input validation
    (asserts! (validate-schema-definition schema-definition) ERR-INVALID-SCHEMA)
    (asserts! (> field-count u0) ERR-INVALID-SCHEMA)
    (asserts! (<= field-count u50) ERR-INVALID-SCHEMA)
    (asserts! (> (len schema-name) u0) ERR-INVALID-SCHEMA)
    
    ;; Create schema
    (map-set database-schemas
      { schema-id: schema-id }
      {
        creator: tx-sender,
        schema-name: schema-name,
        schema-definition: schema-definition,
        field-count: field-count,
        is-public: is-public,
        created-at: block-height,
        record-count: u0,
        storage-used: u0
      })
    
    ;; Grant full permissions to creator
    (map-set access-permissions
      { schema-id: schema-id, user: tx-sender }
      { can-read: true, can-write: true, can-admin: true, granted-by: tx-sender, granted-at: block-height })
    
    ;; Update state
    (var-set next-schema-id (+ schema-id u1))
    
    (ok schema-id)))

;; Insert new data record
(define-public (insert-record (schema-id uint) (data-content (string-ascii 5000)) (data-hash (string-ascii 64)) (access-level uint) (tags (string-ascii 200)))
  (let ((schema-data (unwrap! (map-get? database-schemas { schema-id: schema-id }) ERR-SCHEMA-NOT-FOUND))
        (record-id (var-get next-record-id)))
    
    ;; Validation and permission checks
    (asserts! (validate-record-data data-content) ERR-INVALID-SCHEMA)
    (asserts! (> (len data-hash) u0) ERR-INVALID-SCHEMA)
    (asserts! (<= access-level u3) ERR-INVALID-SCHEMA)
    (asserts! (or (get is-public schema-data) 
                  (has-permission schema-id tx-sender "write")
                  (is-eq (get creator schema-data) tx-sender)) ERR-PERMISSION-DENIED)
    (asserts! (< (get record-count schema-data) MAX-RECORDS-PER-SCHEMA) ERR-STORAGE-LIMIT-EXCEEDED)
    
    ;; Payment for storage
    (try! (stx-transfer? STORAGE-FEE tx-sender (as-contract tx-sender)))
    
    ;; Create record
    (map-set data-records
      { schema-id: schema-id, record-id: record-id }
      {
        owner: tx-sender,
        data-hash: data-hash,
        data-content: data-content,
        version: u1,
        created-at: block-height,
        updated-at: block-height,
        access-level: access-level,
        tags: tags
      })
    
    ;; Update schema statistics
    (map-set database-schemas
      { schema-id: schema-id }
      (merge schema-data {
        record-count: (+ (get record-count schema-data) u1),
        storage-used: (+ (get storage-used schema-data) (len data-content))
      }))
    
    ;; Update global state
    (var-set next-record-id (+ record-id u1))
    (var-set total-records (+ (var-get total-records) u1))
    (var-set total-storage-used (+ (var-get total-storage-used) (len data-content)))
    
    (ok record-id)))

;; Update existing record
(define-public (update-record (schema-id uint) (record-id uint) (new-data (string-ascii 5000)) (new-hash (string-ascii 64)))
  (let ((record-data (unwrap! (map-get? data-records { schema-id: schema-id, record-id: record-id }) ERR-RECORD-NOT-FOUND))
        (schema-data (unwrap! (map-get? database-schemas { schema-id: schema-id }) ERR-SCHEMA-NOT-FOUND)))
    
    ;; Validation and permission checks
    (asserts! (validate-record-data new-data) ERR-INVALID-SCHEMA)
    (asserts! (or (is-eq (get owner record-data) tx-sender)
                  (has-permission schema-id tx-sender "write")) ERR-PERMISSION-DENIED)
    
    ;; Update record
    (map-set data-records
      { schema-id: schema-id, record-id: record-id }
      (merge record-data {
        data-content: new-data,
        data-hash: new-hash,
        version: (+ (get version record-data) u1),
        updated-at: block-height
      }))
    
    (ok true)))

;; Grant access permissions to user
(define-public (grant-access (schema-id uint) (user principal) (can-read bool) (can-write bool) (can-admin bool))
  (let ((schema-data (unwrap! (map-get? database-schemas { schema-id: schema-id }) ERR-SCHEMA-NOT-FOUND)))
    (asserts! (or (is-eq (get creator schema-data) tx-sender)
                  (has-permission schema-id tx-sender "admin")) ERR-NOT-AUTHORIZED)
    
    (map-set access-permissions
      { schema-id: schema-id, user: user }
      { can-read: can-read, can-write: can-write, can-admin: can-admin, granted-by: tx-sender, granted-at: block-height })
    
    (ok true)))

;; Query records by schema with filtering
(define-public (query-records (schema-id uint) (filter-tag (string-ascii 50)) (limit uint))
  (let ((schema-data (unwrap! (map-get? database-schemas { schema-id: schema-id }) ERR-SCHEMA-NOT-FOUND)))
    (asserts! (or (get is-public schema-data)
                  (has-permission schema-id tx-sender "read")
                  (is-eq (get creator schema-data) tx-sender)) ERR-PERMISSION-DENIED)
    (asserts! (<= limit u100) ERR-INVALID-QUERY)
    
    ;; Return query metadata (actual implementation would return filtered results)
    (ok {
      schema-id: schema-id,
      total-records: (get record-count schema-data),
      filter-applied: filter-tag,
      query-limit: limit,
      query-timestamp: block-height
    })))

;; Register as storage provider
(define-public (register-storage-provider (capacity uint) (fee-rate uint))
  (begin
    (asserts! (> capacity u0) ERR-INVALID-SCHEMA)
    (asserts! (<= fee-rate u1000000) ERR-INVALID-SCHEMA) ;; Max 1 STX per MB
    
    (map-set storage-providers
      { provider: tx-sender }
      { 
        is-active: true, 
        storage-capacity: capacity, 
        storage-used: u0, 
        reputation: u100,
        fee-rate: fee-rate 
      })
    
    (ok true)))

;; Get schema information
(define-read-only (get-schema (schema-id uint))
  (map-get? database-schemas { schema-id: schema-id }))

;; Get record data
(define-read-only (get-record (schema-id uint) (record-id uint))
  (map-get? data-records { schema-id: schema-id, record-id: record-id }))

;; Get user permissions for schema
(define-read-only (get-permissions (schema-id uint) (user principal))
  (map-get? access-permissions { schema-id: schema-id, user: user }))

;; Get database statistics
(define-read-only (get-database-stats)
  {
    total-schemas: (- (var-get next-schema-id) u1),
    total-records: (var-get total-records),
    total-storage-used: (var-get total-storage-used),
    storage-fee: STORAGE-FEE,
    contract-balance: (stx-get-balance (as-contract tx-sender))
  })