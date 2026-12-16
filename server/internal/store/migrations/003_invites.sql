CREATE TABLE IF NOT EXISTS family_invites (
    id UUID UNIQUE NOT NULL DEFAULT uuid(),
    code VARCHAR PRIMARY KEY,
    baby_id UUID NOT NULL,
    name VARCHAR NOT NULL,
    relationship VARCHAR NOT NULL,
    can_edit BOOLEAN NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT current_timestamp,
    accepted_by UUID,
    UNIQUE (baby_id, accepted_by)
)
