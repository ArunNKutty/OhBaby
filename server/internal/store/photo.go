package store

import (
	"context"
	"database/sql"
)

// Photo returns the version of the baby's photo, and the photo (base64) when it
// is not the version the caller has. A removed photo is nil.
func (s *Store) Photo(ctx context.Context, userID, babyID string, have int64) (*string, int64, error) {
	if err := s.access(ctx, userID, babyID, false); err != nil {
		return nil, 0, err
	}
	var photo sql.NullString
	var version int64
	err := s.db.QueryRowContext(ctx, `
		SELECT IF(coalesce(photo_version, 0) = ?, NULL, photo), coalesce(photo_version, 0)
		FROM babies WHERE id = ?`, have, babyID).Scan(&photo, &version)
	if err != nil || !photo.Valid {
		return nil, version, err
	}
	return &photo.String, version, nil
}

// SetPhoto replaces the photo, or removes it when nil, and returns the new version.
func (s *Store) SetPhoto(ctx context.Context, userID, babyID string, photo *string) (int64, error) {
	if err := s.access(ctx, userID, babyID, true); err != nil {
		return 0, err
	}
	if err := s.exec(ctx, `UPDATE babies SET photo = ?, photo_version = nextval('change_seq') WHERE id = ?`, photo, babyID); err != nil {
		return 0, err
	}
	var version int64
	err := s.db.QueryRowContext(ctx, `SELECT photo_version FROM babies WHERE id = ?`, babyID).Scan(&version)
	return version, err
}
