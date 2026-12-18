-- People who accept an invite become members of the baby, with this permission.
ALTER TABLE memberships ADD COLUMN IF NOT EXISTS can_edit BOOLEAN DEFAULT TRUE;

INSERT INTO memberships (user_id, baby_id, role, can_edit)
SELECT i.accepted_by, i.baby_id, 'partner', i.can_edit
FROM family_invites i
WHERE i.accepted_by IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM memberships m WHERE m.user_id = i.accepted_by AND m.baby_id = i.baby_id)
