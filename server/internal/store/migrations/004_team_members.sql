-- People who accept an invite become members of the baby, with this permission.
ALTER TABLE memberships ADD COLUMN IF NOT EXISTS can_edit BOOLEAN DEFAULT TRUE;

INSERT INTO memberships (user_id, baby_id, role, can_edit)
SELECT i.accepted_by, i.baby_id, 'partner', i.can_edit
FROM family_invites i
WHERE i.accepted_by IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM memberships m WHERE m.user_id = i.accepted_by AND m.role = 'partner')
  -- Someone others have joined has a family already.
  AND NOT EXISTS (SELECT 1 FROM memberships m JOIN family_invites f ON f.baby_id = m.baby_id AND f.accepted_by IS NOT NULL
                  WHERE m.user_id = i.accepted_by AND m.role = 'owner')
-- A person belongs to one family: the first they joined.
QUALIFY row_number() OVER (PARTITION BY i.accepted_by ORDER BY i.created_at, i.code) = 1;

-- An accepted invite that made nobody a member would still read as "Joined",
-- and would block that person from accepting a new one.
DELETE FROM family_invites
WHERE accepted_by IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM memberships m WHERE m.user_id = family_invites.accepted_by AND m.baby_id = family_invites.baby_id);

-- Nobody can now join the baby a new member has left behind.
DELETE FROM family_invites
WHERE accepted_by IS NULL
  AND baby_id IN (SELECT o.baby_id FROM memberships o JOIN memberships p ON p.user_id = o.user_id AND p.role = 'partner' WHERE o.role = 'owner')
