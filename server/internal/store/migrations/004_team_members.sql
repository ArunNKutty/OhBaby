-- People who accept an invite become members of the baby, with this permission.
ALTER TABLE memberships ADD COLUMN IF NOT EXISTS can_edit BOOLEAN DEFAULT TRUE;

INSERT INTO memberships (user_id, baby_id, role, can_edit)
SELECT i.accepted_by, i.baby_id, 'partner', i.can_edit
FROM family_invites i
WHERE i.accepted_by IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM memberships m WHERE m.user_id = i.accepted_by AND m.role = 'partner')
-- A person belongs to one family: the first they joined.
QUALIFY row_number() OVER (PARTITION BY i.accepted_by ORDER BY i.created_at, i.code) = 1
