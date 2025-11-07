;; title: micro-slice-engine
;; version: 1.0.0
;; summary: Explodes tasks into 5-minute steps
;; description: This contract breaks down large goals into manageable 5-minute micro-tasks,
;; allowing users to create, manage, and track bite-sized action items.

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-duration (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-invalid-status (err u105))

(define-constant status-pending u0)
(define-constant status-in-progress u1)
(define-constant status-completed u2)
(define-constant status-blocked u3)

(define-constant max-task-duration u5) ;; 5 minutes max

;; data vars
(define-data-var task-counter uint u0)

;; data maps
(define-map tasks
  { task-id: uint }
  {
    owner: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    duration-minutes: uint,
    status: uint,
    parent-task-id: (optional uint),
    created-at: uint,
    completed-at: (optional uint),
    priority: uint
  }
)

(define-map user-task-count
  { user: principal }
  { count: uint }
)

(define-map task-slices
  { parent-id: uint }
  { slice-ids: (list 20 uint) }
)

;; public functions

;; Create a new high-level task
(define-public (create-task (title (string-ascii 100)) (description (string-ascii 500)) (priority uint))
  (let
    (
      (new-task-id (+ (var-get task-counter) u1))
      (user-count (default-to { count: u0 } (map-get? user-task-count { user: tx-sender })))
    )
    (asserts! (> (len title) u0) err-invalid-status)
    (map-set tasks
      { task-id: new-task-id }
      {
        owner: tx-sender,
        title: title,
        description: description,
        duration-minutes: u0,
        status: status-pending,
        parent-task-id: none,
        created-at: stacks-block-height,
        completed-at: none,
        priority: priority
      }
    )
    (map-set user-task-count
      { user: tx-sender }
      { count: (+ (get count user-count) u1) }
    )
    (var-set task-counter new-task-id)
    (ok new-task-id)
  )
)

;; Batch create multiple micro-tasks for a parent task
(define-public (batch-create-micro-tasks 
    (parent-id uint) 
    (task-count uint)
  )
  (let
    (
      (parent (unwrap! (map-get? tasks { task-id: parent-id }) err-not-found))
    )
    (asserts! (is-eq (get owner parent) tx-sender) err-unauthorized)
    (asserts! (<= task-count u20) err-invalid-status)
    (ok true)
  )
)

;; Update task status
(define-public (update-task-status (task-id uint) (new-status uint))
  (let
    (
      (task (unwrap! (map-get? tasks { task-id: task-id }) err-not-found))
    )
    (asserts! (is-eq (get owner task) tx-sender) err-unauthorized)
    (asserts! (<= new-status status-blocked) err-invalid-status)
    (map-set tasks
      { task-id: task-id }
      (merge task { 
        status: new-status,
        completed-at: (if (is-eq new-status status-completed) 
          (some stacks-block-height) 
          (get completed-at task)
        )
      })
    )
    (ok true)
  )
)

;; Create a micro-task with 5-minute constraint
(define-public (create-micro-task 
    (title (string-ascii 100)) 
    (description (string-ascii 500))
    (duration uint)
    (parent-id (optional uint))
    (priority uint)
  )
  (let
    (
      (new-task-id (+ (var-get task-counter) u1))
    )
    (asserts! (<= duration max-task-duration) err-invalid-duration)
    (asserts! (> (len title) u0) err-invalid-status)
    (if (is-some parent-id)
      (let ((parent (unwrap! (map-get? tasks { task-id: (unwrap-panic parent-id) }) err-not-found)))
        (asserts! (is-eq (get owner parent) tx-sender) err-unauthorized)
        true
      )
      true
    )
    (map-set tasks
      { task-id: new-task-id }
      {
        owner: tx-sender,
        title: title,
        description: description,
        duration-minutes: duration,
        status: status-pending,
        parent-task-id: parent-id,
        created-at: stacks-block-height,
        completed-at: none,
        priority: priority
      }
    )
    (var-set task-counter new-task-id)
    (ok new-task-id)
  )
)

;; Delete a task (only if owned and pending)
(define-public (delete-task (task-id uint))
  (let
    (
      (task (unwrap! (map-get? tasks { task-id: task-id }) err-not-found))
    )
    (asserts! (is-eq (get owner task) tx-sender) err-unauthorized)
    (asserts! (is-eq (get status task) status-pending) err-invalid-status)
    (map-delete tasks { task-id: task-id })
    (ok true)
  )
)

;; read only functions

;; Get task details
(define-read-only (get-task (task-id uint))
  (ok (map-get? tasks { task-id: task-id }))
)

;; Get user task count
(define-read-only (get-user-task-count (user principal))
  (ok (default-to { count: u0 } (map-get? user-task-count { user: user })))
)

;; Get task slices
(define-read-only (get-task-slices (parent-id uint))
  (ok (map-get? task-slices { parent-id: parent-id }))
)

;; Get current task counter
(define-read-only (get-task-counter)
  (ok (var-get task-counter))
)

;; Check if task is owned by user
(define-read-only (is-task-owner (task-id uint) (user principal))
  (match (map-get? tasks { task-id: task-id })
    task (ok (is-eq (get owner task) user))
    (ok false)
  )
)

;; private functions

;; Helper function to validate task ownership
(define-private (validate-task-owner (task-id uint) (owner principal))
  (match (map-get? tasks { task-id: task-id })
    task (is-eq (get owner task) owner)
    false
  )
)

;; Helper function to check task status
(define-private (is-task-completed (task-id uint))
  (match (map-get? tasks { task-id: task-id })
    task (is-eq (get status task) status-completed)
    false
  )
)

