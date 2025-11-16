-- This schema defines the foundational tables for the Funk Foods Inventory Management System.
-- It is designed to be the single source of truth for all stock, including raw materials and finished goods.

-- Enable UUID generation
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- Locations where inventory is stored.
-- This can be our own warehouse, a 3PL, or a logical location.
CREATE TABLE locations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(255) NOT NULL UNIQUE,
    description TEXT,
    is_internal BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Stock Keeping Units (SKUs) represent the unique products we manage.
CREATE TABLE skus (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sku_code VARCHAR(100) NOT NULL UNIQUE,
    name VARCHAR(255) NOT NULL,
    description TEXT,
    type VARCHAR(50) NOT NULL CHECK (type IN ('FinishedGood', 'RawMaterial')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Batches represent a specific production run of an SKU.
-- All inventory is tracked at the batch level for expiry and traceability.
CREATE TABLE batches (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sku_id UUID NOT NULL REFERENCES skus(id),
    batch_number VARCHAR(100) NOT NULL,
    expiry_date TIMESTAMPTZ,
    date_of_manufacture TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (sku_id, batch_number)
);

-- The immutable, append-only ledger of all stock movements.
-- This table is the heart of the system.
CREATE TABLE stock_ledger_entries (
    id BIGSERIAL PRIMARY KEY,
    entry_id UUID NOT NULL UNIQUE DEFAULT gen_random_uuid(),
    sku_id UUID NOT NULL REFERENCES skus(id),
    batch_id UUID NOT NULL REFERENCES batches(id),
    location_id UUID NOT NULL REFERENCES locations(id),
    quantity_change INT NOT NULL,
    new_quantity_on_hand INT NOT NULL,
    transaction_type VARCHAR(50) NOT NULL, -- e.g., 'Sale', 'StockIn', 'Waste-Expired', 'ProductionCreateFG'
    transaction_id UUID NOT NULL, -- Reference to an order, adjustment request, etc.
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Indexes for performance-critical queries on the ledger.
CREATE INDEX ON stock_ledger_entries (sku_id, location_id);
CREATE INDEX ON stock_ledger_entries (batch_id);
CREATE INDEX ON stock_ledger_entries (created_at);

-- Temporary holds on stock for checkouts or B2B allocations.
CREATE TABLE reservations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sku_id UUID NOT NULL REFERENCES skus(id),
    location_id UUID NOT NULL REFERENCES locations(id),
    quantity INT NOT NULL CHECK (quantity > 0),
    type VARCHAR(50) NOT NULL, -- e.g., 'D2C-Checkout', 'B2B-Allocation'
    reference_id VARCHAR(255) NOT NULL, -- e.g., Shopify checkout ID or B2B Quote ID
    expires_at TIMESTAMPTZ NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX ON reservations (expires_at);
CREATE INDEX ON reservations (sku_id, location_id);

-- RBAC: Users of the system.
CREATE TABLE users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email VARCHAR(255) NOT NULL UNIQUE,
    name VARCHAR(255) NOT NULL,
    hashed_password TEXT NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- RBAC: Roles that can be assigned to users.
CREATE TABLE roles (
    id SERIAL PRIMARY KEY,
    name VARCHAR(50) NOT NULL UNIQUE -- e.g., 'WarehouseOperator', 'FinanceManager', 'Admin'
);

-- RBAC: Specific permissions that define what actions can be taken.
CREATE TABLE permissions (
    id SERIAL PRIMARY KEY,
    name VARCHAR(100) NOT NULL UNIQUE -- e.g., 'stock_adjustment:create', 'stock_adjustment:approve'
);

-- RBAC: Join table for many-to-many relationship between roles and permissions.
CREATE TABLE role_permissions (
    role_id INT NOT NULL REFERENCES roles(id) ON DELETE CASCADE,
    permission_id INT NOT NULL REFERENCES permissions(id) ON DELETE CASCADE,
    PRIMARY KEY (role_id, permission_id)
);

-- RBAC: Join table for many-to-many relationship between users and roles.
CREATE TABLE user_roles (
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    role_id INT NOT NULL REFERENCES roles(id) ON DELETE CASCADE,
    PRIMARY KEY (user_id, role_id)
);

-- Requests for manual stock adjustments, subject to maker-checker approval.
CREATE TABLE stock_adjustment_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sku_id UUID NOT NULL REFERENCES skus(id),
    batch_id UUID NOT NULL REFERENCES batches(id),
    location_id UUID NOT NULL REFERENCES locations(id),
    quantity_change INT NOT NULL,
    reason VARCHAR(50) NOT NULL, -- e.g., 'Waste-Expired', 'Damaged', 'StockCorrection'
    notes TEXT,
    status VARCHAR(50) NOT NULL DEFAULT 'PendingApproval' CHECK (status IN ('PendingApproval', 'Approved', 'Rejected')),
    requested_by_id UUID NOT NULL REFERENCES users(id),
    approved_by_id UUID REFERENCES users(id), -- Nullable until approved
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX ON stock_adjustment_requests (status);
