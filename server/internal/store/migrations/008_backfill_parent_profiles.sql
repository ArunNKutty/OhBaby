-- Backfill parent names and roles for production data created before onboarding.

UPDATE users u
SET display_name = sub.name
FROM (
    SELECT accepted_by AS user_id, name
    FROM family_invites
    WHERE accepted_by IS NOT NULL
    QUALIFY row_number() OVER (PARTITION BY accepted_by ORDER BY created_at, code) = 1
) sub
WHERE u.id = sub.user_id
  AND (u.display_name IS NULL OR trim(u.display_name) = '');

UPDATE memberships m
SET relationship = sub.relationship
FROM (
    SELECT accepted_by AS user_id, baby_id, relationship
    FROM family_invites
    WHERE accepted_by IS NOT NULL
    QUALIFY row_number() OVER (PARTITION BY accepted_by, baby_id ORDER BY created_at, code) = 1
) sub
WHERE m.user_id = sub.user_id
  AND m.baby_id = sub.baby_id
  AND m.role = 'partner'
  AND (m.relationship IS NULL OR trim(m.relationship) = '');

UPDATE memberships
SET relationship = 'Parent'
WHERE role = 'owner'
  AND (relationship IS NULL OR trim(relationship) = '');

UPDATE users
SET display_name = split_part(email, '@', 1)
WHERE (display_name IS NULL OR trim(display_name) = '')
  AND email IS NOT NULL
  AND position('@' IN email) > 1;