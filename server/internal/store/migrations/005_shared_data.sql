-- Version 2 was once another migration, so databases created then recorded it
-- as applied and never got the appointments table.
CREATE TABLE IF NOT EXISTS appointments (
    id UUID PRIMARY KEY,
    baby_id UUID NOT NULL,
    kind VARCHAR NOT NULL,
    title VARCHAR NOT NULL,
    start_utc TIMESTAMPTZ NOT NULL,
    with_whom VARCHAR NOT NULL DEFAULT '',
    place VARCHAR NOT NULL DEFAULT '',
    notes VARCHAR NOT NULL DEFAULT '',
    visit_notes VARCHAR NOT NULL DEFAULT '',
    created_by UUID NOT NULL,
    updated_at TIMESTAMPTZ NOT NULL,
    deleted_at TIMESTAMPTZ,
    change_no BIGINT NOT NULL DEFAULT nextval('change_seq')
);

-- The baby's photo, base64, so that the whole family sees it.
ALTER TABLE babies ADD COLUMN IF NOT EXISTS photo VARCHAR;

ALTER TABLE babies ADD COLUMN IF NOT EXISTS photo_version BIGINT
