;; title: chain-builder
;; version: 1.0.0
;; summary: Links steps with automatic next action
;; description: This contract creates sequential chains of tasks where completing
;; one task automatically unlocks and reveals the next task in the sequence.

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-sequence (err u203))
(define-constant err-task-not-completed (err u204))
(define-constant err-chain-complete (err u205))
(define-constant err-already-linked (err u206))

(define-constant chain-status-active u0)
(define-constant chain-status-completed u1)
(define-constant chain-status-paused u2)

;; data vars
(define-data-var chain-counter uint u0)

;; data maps
(define-map chains
  { chain-id: uint }
  {
    owner: principal,
    name: (string-ascii 100),
    description: (string-ascii 500),
    status: uint,
    total-tasks: uint,
    completed-tasks: uint,
    current-task-index: uint,
    created-at: uint,
    completed-at: (optional uint)
  }
)

(define-map chain-tasks
  { chain-id: uint, task-index: uint }
  {
    task-id: uint,
    completed: bool,
    unlocked: bool,
    completed-at: (optional uint)
  }
)

(define-map task-links
  { task-id: uint }
  {
    next-task-id: (optional uint),
    prev-task-id: (optional uint),
    chain-id: uint
  }
)

(define-map user-chain-count
  { user: principal }
  { count: uint }
)

;; public functions

;; Create a new task chain
(define-public (create-chain (name (string-ascii 100)) (description (string-ascii 500)))
  (let
    (
      (new-chain-id (+ (var-get chain-counter) u1))
      (user-count (default-to { count: u0 } (map-get? user-chain-count { user: tx-sender })))
    )
    (asserts! (> (len name) u0) err-invalid-sequence)
    (map-set chains
      { chain-id: new-chain-id }
      {
        owner: tx-sender,
        name: name,
        description: description,
        status: chain-status-active,
        total-tasks: u0,
        completed-tasks: u0,
        current-task-index: u0,
        created-at: stacks-block-height,
        completed-at: none
      }
    )
    (map-set user-chain-count
      { user: tx-sender }
      { count: (+ (get count user-count) u1) }
    )
    (var-set chain-counter new-chain-id)
    (ok new-chain-id)
  )
)

;; Link a task to a chain
(define-public (link-task (cid uint) (task-id uint) (task-index uint))
  (let
    (
      (chain (unwrap! (map-get? chains { chain-id: cid }) err-not-found))
    )
    (asserts! (is-eq (get owner chain) tx-sender) err-unauthorized)
    (asserts! (is-none (map-get? chain-tasks { chain-id: cid, task-index: task-index })) err-already-linked)
    
    ;; Add task to chain
    (map-set chain-tasks
      { chain-id: cid, task-index: task-index }
      {
        task-id: task-id,
        completed: false,
        unlocked: (if (is-eq task-index u0) true false),
        completed-at: none
      }
    )
    
    ;; Update chain total tasks
    (map-set chains
      { chain-id: cid }
      (merge chain { total-tasks: (+ (get total-tasks chain) u1) })
    )
    
    (ok true)
  )
)

;; Link multiple tasks in sequence
(define-public (link-tasks (cid uint) (task-ids (list 20 uint)))
  (let
    (
      (chain (unwrap! (map-get? chains { chain-id: cid }) err-not-found))
    )
    (asserts! (is-eq (get owner chain) tx-sender) err-unauthorized)
    (ok (fold link-task-iterator task-ids { chain-id: cid, index: u0, success: true }))
  )
)

;; Complete a task in the chain and unlock the next
(define-public (complete-task (cid uint) (task-index uint))
  (let
    (
      (chain (unwrap! (map-get? chains { chain-id: cid }) err-not-found))
      (chain-task (unwrap! (map-get? chain-tasks { chain-id: cid, task-index: task-index }) err-not-found))
    )
    (asserts! (is-eq (get owner chain) tx-sender) err-unauthorized)
    (asserts! (get unlocked chain-task) err-task-not-completed)
    (asserts! (not (get completed chain-task)) err-chain-complete)
    
    ;; Mark current task as completed
    (map-set chain-tasks
      { chain-id: cid, task-index: task-index }
      (merge chain-task { 
        completed: true,
        completed-at: (some stacks-block-height)
      })
    )
    
    ;; Unlock next task
    (let ((next-index (+ task-index u1)))
      (match (map-get? chain-tasks { chain-id: cid, task-index: next-index })
        next-task (map-set chain-tasks
          { chain-id: cid, task-index: next-index }
          (merge next-task { unlocked: true })
        )
        true
      )
    )
    
    ;; Update chain progress
    (let ((new-completed (+ (get completed-tasks chain) u1)))
      (map-set chains
        { chain-id: cid }
        (merge chain {
          completed-tasks: new-completed,
          current-task-index: (+ task-index u1),
          status: (if (is-eq new-completed (get total-tasks chain)) 
            chain-status-completed 
            (get status chain)
          ),
          completed-at: (if (is-eq new-completed (get total-tasks chain))
            (some stacks-block-height)
            none
          )
        })
      )
    )
    
    (ok true)
  )
)

;; Pause or resume a chain
(define-public (update-chain-status (cid uint) (new-status uint))
  (let
    (
      (chain (unwrap! (map-get? chains { chain-id: cid }) err-not-found))
    )
    (asserts! (is-eq (get owner chain) tx-sender) err-unauthorized)
    (asserts! (<= new-status chain-status-paused) err-invalid-sequence)
    (map-set chains
      { chain-id: cid }
      (merge chain { status: new-status })
    )
    (ok true)
  )
)

;; read only functions

;; Get chain details
(define-read-only (get-chain (cid uint))
  (ok (map-get? chains { chain-id: cid }))
)

;; Get next unlocked task in chain
(define-read-only (get-next-task (cid uint))
  (let
    (
      (chain (unwrap! (map-get? chains { chain-id: cid }) err-not-found))
      (current-index (get current-task-index chain))
    )
    (ok (map-get? chain-tasks { chain-id: cid, task-index: current-index }))
  )
)

;; Get task in chain by index
(define-read-only (get-chain-task (cid uint) (task-index uint))
  (ok (map-get? chain-tasks { chain-id: cid, task-index: task-index }))
)

;; Get chain progress percentage
(define-read-only (get-chain-progress (cid uint))
  (match (map-get? chains { chain-id: cid })
    chain-data
      (if (> (get total-tasks chain-data) u0)
        (ok (/ (* (get completed-tasks chain-data) u100) (get total-tasks chain-data)))
        (ok u0)
      )
    err-not-found
  )
)

;; Get user's chain count
(define-read-only (get-user-chain-count (user principal))
  (ok (default-to { count: u0 } (map-get? user-chain-count { user: user })))
)

;; Get current chain counter
(define-read-only (get-chain-counter)
  (ok (var-get chain-counter))
)

;; Check if chain is complete
(define-read-only (is-chain-complete (cid uint))
  (match (map-get? chains { chain-id: cid })
    chain-data (ok (is-eq (get status chain-data) chain-status-completed))
    err-not-found
  )
)

;; private functions

;; Helper for linking tasks in fold
(define-private (link-task-iterator 
    (task-id uint) 
    (state { chain-id: uint, index: uint, success: bool })
  )
  (if (get success state)
    (match (map-get? chains { chain-id: (get chain-id state) })
      chain-data
        (begin
          (map-set chain-tasks
            { chain-id: (get chain-id state), task-index: (get index state) }
            {
              task-id: task-id,
              completed: false,
              unlocked: (if (is-eq (get index state) u0) true false),
              completed-at: none
            }
          )
          { chain-id: (get chain-id state), index: (+ (get index state) u1), success: true }
        )
      { chain-id: (get chain-id state), index: (get index state), success: false }
    )
    state
  )
)

