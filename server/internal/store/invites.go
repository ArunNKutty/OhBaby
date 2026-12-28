package store

import (
	"context"
	"database/sql"
	"errors"
	"time"
)

type Invite struct {
	ID           string    `json:"id"`
	Code         string    `json:"code,omitempty"`
	Name         string    `json:"name"`
	Relationship string    `json:"relationship"`
	CanEdit      bool      `json:"can_edit"`
	CreatedAt    time.Time `json:"created_at"`
}

func (s *Store) CreateInvite(ctx context.Context, user, baby string, invite Invite) (Invite, error) {
	err := s.db.QueryRowContext(ctx, `
		INSERT INTO family_invites (code, baby_id, name, relationship, can_edit)
		SELECT ?, baby_id, ?, ?, ? FROM memberships
		WHERE user_id = ? AND baby_id = ? AND role = 'owner'
			AND NOT EXISTS (SELECT 1 FROM memberships WHERE user_id = ? AND role = 'partner')
		RETURNING id::VARCHAR, created_at`, invite.Code, invite.Name, invite.Relationship, invite.CanEdit, user, baby, user).
		Scan(&invite.ID, &invite.CreatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return Invite{}, ErrNotFound
	}
	return invite, err
}

// RevokeInvite cancels a pending invite, or removes the access of the person who
// accepted it. Only the owner may.
func (s *Store) RevokeInvite(ctx context.Context, user, baby, id string) error {
	if role, err := s.role(ctx, user, baby); err != nil || role != "owner" {
		return ErrNotFound
	}
	var found int
	if err := s.db.QueryRowContext(ctx, `SELECT count(*) FROM family_invites WHERE id = ? AND baby_id = ?`, id, baby).Scan(&found); err != nil {
		return err
	}
	if found == 0 {
		return ErrNotFound
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.ExecContext(ctx, `
		DELETE FROM memberships WHERE role = 'partner' AND baby_id = ?
		AND user_id IN (SELECT accepted_by FROM family_invites WHERE id = ? AND baby_id = ?)`, baby, id, baby); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM family_invites WHERE id = ? AND baby_id = ?`, id, baby); err != nil {
		return err
	}
	return tx.Commit()
}

// Family lists the people invited to the baby. Any member sees who joined; only
// the owner sees the pending invites and their codes. Someone who joined is
// shown as who they say they are to the baby, not as the inviter put it.
func (s *Store) Family(ctx context.Context, user, baby string) ([]Invite, string, error) {
	role, err := s.role(ctx, user, baby)
	if err != nil {
		return nil, "", err
	}
	rows, err := s.db.QueryContext(ctx, `
		SELECT id::VARCHAR, IF(accepted_by IS NULL, code, ''), name,
			coalesce((SELECT nullif(m.relationship, '') FROM memberships m
				WHERE m.user_id = family_invites.accepted_by AND m.baby_id = family_invites.baby_id), relationship),
			can_edit, created_at
		FROM family_invites WHERE baby_id = ? AND
			(accepted_by IS NOT NULL OR (? AND created_at > now() - INTERVAL '7 days'))
			AND accepted_by IS DISTINCT FROM ?
		ORDER BY created_at`, baby, role == "owner", user)
	if err != nil {
		return nil, "", err
	}
	defer rows.Close()
	invites := []Invite{}
	for rows.Next() {
		var i Invite
		if err := rows.Scan(&i.ID, &i.Code, &i.Name, &i.Relationship, &i.CanEdit, &i.CreatedAt); err != nil {
			return nil, "", err
		}
		invites = append(invites, i)
	}
	return invites, role, rows.Err()
}

// AcceptInvite makes the user a member of the invited baby, with the permission
// the owner chose, and returns that baby. A person belongs to one family at a
// time, so a second invite is refused with ErrConflict until the first is gone.
func (s *Store) AcceptInvite(ctx context.Context, user, code string) (Baby, error) {
	var elsewhere int
	if err := s.db.QueryRowContext(ctx, `
		SELECT count(*) FROM memberships WHERE role = 'partner'
		AND baby_id NOT IN (SELECT baby_id FROM family_invites WHERE code = ?)
		AND (user_id = ? OR baby_id IN (SELECT baby_id FROM memberships WHERE user_id = ? AND role = 'owner'))`, code, user, user).Scan(&elsewhere); err != nil {
		return Baby{}, err
	}
	if elsewhere > 0 {
		return Baby{}, ErrConflict
	}
	// Claim in one statement so two people opening the same link cannot both join.
	err := s.exec(ctx, `
		UPDATE family_invites SET accepted_by = ?
		WHERE code = ? AND accepted_by IS NULL AND created_at > now() - INTERVAL '7 days'
		  AND EXISTS (SELECT 1 FROM users WHERE id = ?)
		  AND baby_id NOT IN (SELECT baby_id FROM memberships WHERE user_id = ?)`, user, code, user, user)
	if err != nil {
		return Baby{}, err
	}
	// Reopening the link on the same account is safe, including after a lost
	// response: the membership is added again only if it is missing.
	err = s.exec(ctx, `
		INSERT INTO memberships (user_id, baby_id, role, can_edit, relationship)
		SELECT accepted_by, baby_id, 'partner', can_edit, relationship FROM family_invites
		WHERE accepted_by = ? AND code = ?
		ON CONFLICT DO NOTHING`, user, code)
	if err != nil {
		return Baby{}, err
	}
	var babyID dbID
	err = s.db.QueryRowContext(ctx, `SELECT baby_id FROM family_invites WHERE accepted_by = ? AND code = ?`, user, code).Scan(&babyID)
	if errors.Is(err, sql.ErrNoRows) {
		return Baby{}, ErrNotFound
	}
	if err != nil {
		return Baby{}, err
	}
	// Nobody can now join the baby this person has left behind.
	err = s.exec(ctx, `DELETE FROM family_invites WHERE accepted_by IS NULL
		AND baby_id IN (SELECT baby_id FROM memberships WHERE user_id = ? AND role = 'owner')`, user)
	if err != nil {
		return Baby{}, err
	}
	return s.GetBaby(ctx, user, string(babyID))
}
