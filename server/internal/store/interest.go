package store

import (
	"context"
	"time"
)

// SaveInterest notes that the account wants to hear about the bedside button.
// The first time counts.
func (s *Store) SaveInterest(ctx context.Context, userID string) error {
	return s.exec(ctx, `UPDATE users SET button_interest_at = ? WHERE id = ? AND button_interest_at IS NULL`, time.Now().UTC(), userID)
}

// InterestedEmails is who wants to hear about the bedside button, first to ask first.
func (s *Store) InterestedEmails(ctx context.Context) ([]string, error) {
	rows, err := s.db.QueryContext(ctx, `SELECT email FROM users WHERE button_interest_at IS NOT NULL AND deleted_at IS NULL ORDER BY button_interest_at`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var email string
		if err := rows.Scan(&email); err != nil {
			return nil, err
		}
		out = append(out, email)
	}
	return out, rows.Err()
}
