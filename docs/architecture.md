# Inventory Management System: Architectural Proposal

This document outlines the architectural design for the Funk Foods inventory management system. It is designed to be the single source of truth for all stock, including raw materials and finished goods, across multiple sales channels and locations.

## Part 1: Core Principles

- **Single Source of Truth:** The system is the definitive record for all inventory.
- **Immutability:** All stock movements are recorded as immutable transactions in an append-only ledger. Corrections are made by issuing new, compensating transactions, never by modifying history.
- **Separation of Concerns:** Core services have distinct responsibilities. Business logic (e.g., approvals, workflows) is kept separate from the core ledger's responsibility of data integrity.

## Part 2: Core Entities & Services

### Core Entities

- **`SKU`**: Represents a unique product that can be stocked.
  - `type`: `FinishedGood` or `RawMaterial`.
  - Links to `BillOfMaterials` if it is a `FinishedGood`.
- **`Batch`**: A specific production run of an SKU.
  - Tracks `expiry_date` and `date_of_manufacture`.
- **`Location`**: A physical or logical place where stock is held (e.g., "Chennai Warehouse," "Amazon FBA," "Damaged Goods").
- **`StockLedgerEntry`**: An **immutable**, append-only record of every stock movement. This is the heart of the system.
  - `sku_id`, `batch_id`, `location_id`
  - `quantity_change`: The delta (e.g., -10, +500).
  - `new_quantity_on_hand`: The calculated quantity after the change.
  - `transaction_type`: Enum (e.g., `Sale`, `StockIn`, `Transfer`, `ProductionConsumeRM`, `ProductionCreateFG`, `Waste-Expired`, `Damaged`, `R&D-Sample`).
  - `transaction_id`: A reference to the source event (e.g., order ID, adjustment request ID).
  - `timestamp`.
- **`Reservation`**: A temporary, time-limited hold on stock for a specific purpose (e.g., D2C checkout, B2B allocation).
- **`StockAdjustmentRequest`**: A request to make a manual change to inventory levels (e.g., for waste or correction), subject to approval.
  - `status`: `PendingApproval`, `Approved`, `Rejected`.
  - `requested_by`, `approved_by`, `reason`, etc.
- **`User`, `Role`, `Permission`**: Standard entities for implementing Role-Based Access Control (RBAC).

### Primary Backend Services

- **`LedgerService`**: The sole gatekeeper for all stock movements. Its only job is to atomically create new `StockLedgerEntry` records. It is unaware of users, roles, or business workflows.
- **`AvailabilityService`**: Calculates the current "sellable" quantity for an SKU. It sums ledger entries and subtracts active reservations. Optimized for high-speed reads.
- **`OrderService`**: Orchestrates sales channel processes. It creates reservations, confirms payments, and upon success, instructs the `LedgerService` to commit the stock deduction.
- **`ProductionService`**: Manages the creation of Finished Goods by consuming Raw Materials. It orchestrates the calls to the `LedgerService` for both `ProductionConsumeRM` and `ProductionCreateFG` transactions.
- **`StockAdjustmentService`**: Manages the workflow for manual inventory changes (waste, corrections). It handles the creation and approval of `StockAdjustmentRequest`s and enforces RBAC. It only calls the `LedgerService` after a request is approved.
- **`SyncService`**: Responsible for all external communication, such as pushing stock updates to Shopify and pulling data from 3PL/FBA APIs.

## Part 3: Constraint & Failure Mitigation

1.  **Race Condition: Overselling.**
    - **Pattern**: Pessimistic Locking via Reservations + Atomic Database Transactions.
    - **Implementation**: When a checkout is initiated, the `OrderService` attempts to create a `Reservation` within a database transaction that uses `SELECT FOR UPDATE`. This ensures only one process can acquire a lock on the available inventory at a time, preventing two customers from paying for the last item.

2.  **Failure Mode: External API Failures.**
    - **Pattern**: Idempotency Keys & Background Job Queues.
    - **Implementation**: All external API calls (e.g., updating Shopify) are handled by a persistent background job queue. Each job includes a unique idempotency key to prevent duplicate processing on retries.

3.  **Failure Mode: Incorrect Stock Counts.**
    - **Pattern**: Event Sourcing & Audits.
    - **Implementation**: The immutable `StockLedgerEntry` table acts as a complete, traceable event source. Mistakes are corrected by issuing new, compensating transactions. A dedicated `Audit` module will facilitate cycle counts by comparing physical stock against the system's calculated state.

## Part 4: Key Strategic Trade-offs

1.  **Consistency vs. Availability (Product Page View)**
    - **Decision**: Prioritize **Availability**.
    - **Implementation**: Serve slightly delayed (1-2 minutes) stock counts from a fast cache (e.g., Redis) on high-traffic product listing and detail pages. True consistency is enforced only at the start of the checkout process.

2.  **Simplicity vs. Scalability (Ledger Architecture)**
    - **Decision**: **Start simple, design for distribution.**
    - **Implementation**: Begin with a single, centralized relational database (e.g., PostgreSQL). However, all ledger entries are tied to a `location_id`, allowing for future partitioning or sharding by location without changing the core application logic.

## Part 5: Phasing & MVP

1.  **Minimum Viable Product (MVP)**:
    - The centralized ledger for the **Chennai warehouse**.
    - Core services: `LedgerService`, `AvailabilityService`.
    - A basic `OrderService` for **Shopify integration**.
    - Simple internal UIs for manual `StockIn`, `StockCorrection`, and a basic `ProductionService` form.

2.  **Blind Spot to Avoid: Over-engineering Workflows**:
    - **B2B Orders**: For the MVP, handle B2B "soft allocations" by extending the `Reservation` entity with a `B2B-Allocation` type and a longer expiry, avoiding a complex quoting and approval engine initially.
    - **Adjustments**: The initial `StockAdjustmentService` will support a simple two-step maker-checker flow without complex, multi-stage approval chains.
