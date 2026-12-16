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

type SharedLog struct {
	ID      string `json:"id"`
	Name    string `json:"name"`
	CanEdit bool   `json:"can_edit"`
}

// Keep invited logs out of ListBabies: automatic sync adopts the first baby
// and would otherwise upload the recipient's personal outbox to another family.
func (s *Store) entryAccess(ctx context.Context, user, baby string, write bool) error {
	var allowed bool
	err := s.db.QueryRowContext(ctx, `
		SELECT EXISTS (SELECT 1 FROM memberships WHERE user_id = ? AND baby_id = ?)
		    OR EXISTS (SELECT 1 FROM family_invites WHERE accepted_by = ? AND baby_id = ?
		               AND (can_edit OR NOT ?))`, user, baby, user, baby, write).Scan(&allowed)
	if err == nil && !allowed {
		return ErrNotFound
	}
	return err
}

func (s *Store) CreateInvite(ctx context.Context, user, baby string, invite Invite) (Invite, error) {
	err := s.db.QueryRowContext(ctx, `
		INSERT INTO family_invites (code, baby_id, name, relationship, can_edit)
		SELECT ?, baby_id, ?, ?, ? FROM memberships
		WHERE user_id = ? AND baby_id = ? AND role = 'owner'
		RETURNING id::VARCHAR, created_at`, invite.Code, invite.Name, invite.Relationship, invite.CanEdit, user, baby).
		Scan(&invite.ID, &invite.CreatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return Invite{}, ErrNotFound
	}
	return invite, err
}

func (s *Store) RevokeInvite(ctx context.Context, user, baby, id string) error {
	var removed string
	err := s.db.QueryRowContext(ctx, `
		DELETE FROM family_invites WHERE id = ? AND baby_id = ?
		AND baby_id IN (SELECT baby_id FROM memberships WHERE user_id = ? AND role = 'owner')
		RETURNING id::VARCHAR`, id, baby, user).Scan(&removed)
	if errors.Is(err, sql.ErrNoRows) {
		return ErrNotFound
	}
	return err
}

func (s *Store) Family(ctx context.Context, user, baby string) ([]Invite, []SharedLog, error) {
	role, err := s.role(ctx, user, baby)
	if err != nil {
		return nil, nil, err
	}
	if role != "owner" {
		return nil, nil, ErrNotFound
	}
	rows, err := s.db.QueryContext(ctx, `
		SELECT id::VARCHAR, IF(accepted_by IS NULL, code, ''), name, relationship, can_edit, created_at
		FROM family_invites WHERE baby_id = ? AND
			(accepted_by IS NOT NULL OR created_at > now() - INTERVAL '7 days')
		ORDER BY created_at`, baby)
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	invites := []Invite{}
	for rows.Next() {
		var i Invite
		if err := rows.Scan(&i.ID, &i.Code, &i.Name, &i.Relationship, &i.CanEdit, &i.CreatedAt); err != nil {
			return nil, nil, err
		}
		invites = append(invites, i)
	}
	if err := rows.Err(); err != nil {
		return nil, nil, err
	}
	logs, err := s.db.QueryContext(ctx, `
		SELECT b.id::VARCHAR, b.name, i.can_edit FROM family_invites i
		JOIN babies b ON b.id = i.baby_id WHERE i.accepted_by = ? ORDER BY b.name`, user)
	if err != nil {
		return nil, nil, err
	}
	defer logs.Close()
	shared := []SharedLog{}
	for logs.Next() {
		var l SharedLog
		if err := logs.Scan(&l.ID, &l.Name, &l.CanEdit); err != nil {
			return nil, nil, err
		}
		shared = append(shared, l)
	}
	return invites, shared, logs.Err()
}

// Claim in one statement so two people opening the same link cannot both join.
func (s *Store) AcceptInvite(ctx context.Context, user, code string) (SharedLog, error) {
	var log SharedLog
	err := s.exec(ctx, `
		UPDATE family_invites SET accepted_by = ?
		WHERE code = ? AND accepted_by IS NULL AND created_at > now() - INTERVAL '7 days'
		  AND EXISTS (SELECT 1 FROM users WHERE id = ?)
		  AND baby_id NOT IN (SELECT baby_id FROM memberships WHERE user_id = ?)
		  AND baby_id NOT IN (SELECT baby_id FROM family_invites WHERE accepted_by = ?)`, user, code, user, user, user)
	if err != nil {
		return SharedLog{}, err
	}
	// Reopening the link on the same account is safe, including after a lost response.
	err = s.db.QueryRowContext(ctx, `
		SELECT b.id::VARCHAR, b.name, i.can_edit FROM family_invites i
		JOIN babies b ON b.id = i.baby_id WHERE i.accepted_by = ? AND i.code = ?`, user, code).
		Scan(&log.ID, &log.Name, &log.CanEdit)
	if errors.Is(err, sql.ErrNoRows) {
		return SharedLog{}, ErrNotFound
	}
	return log, err
}
