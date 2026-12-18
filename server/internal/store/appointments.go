package store

import (
	"context"
	"database/sql"
	"errors"
	"time"
)

// Appointment is a visit planned for a baby, with notes to fill in afterwards.
type Appointment struct {
	ID         string
	BabyID     string
	Kind       string
	Title      string
	StartUTC   time.Time
	With       string
	Place      string
	Notes      string
	VisitNotes string
	UpdatedAt  time.Time
	DeletedAt  *time.Time
	ChangeNo   int64
}

// UpsertAppointment keeps the version with the latest UpdatedAt and returns it,
// which is not the given one when the server already had a newer change.
func (s *Store) UpsertAppointment(ctx context.Context, userID string, a Appointment) (Appointment, error) {
	if err := s.access(ctx, userID, a.BabyID, true); err != nil {
		return Appointment{}, err
	}
	err := s.exec(ctx, `
		INSERT INTO appointments (
			id, baby_id, kind, title, start_utc, with_whom, place, notes, visit_notes, created_by, updated_at
		) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT (id) DO UPDATE SET
			kind = excluded.kind,
			title = excluded.title,
			start_utc = excluded.start_utc,
			with_whom = excluded.with_whom,
			place = excluded.place,
			notes = excluded.notes,
			visit_notes = excluded.visit_notes,
			updated_at = excluded.updated_at,
			deleted_at = NULL,
			change_no = nextval('change_seq')
		WHERE appointments.baby_id = excluded.baby_id
		  AND appointments.updated_at <= excluded.updated_at`,
		a.ID, a.BabyID, a.Kind, a.Title, a.StartUTC.UTC(), a.With, a.Place, a.Notes, a.VisitNotes, userID, a.UpdatedAt.UTC(),
	)
	if err != nil {
		return Appointment{}, err
	}
	saved, err := s.getAppointment(ctx, a.BabyID, a.ID)
	if errors.Is(err, ErrNotFound) {
		// The id exists, but for another baby.
		return Appointment{}, ErrConflict
	}
	return saved, err
}

// DeleteAppointment deletes unless the appointment changed after at, and
// returns what is stored then. The row stays, without its texts, so that other
// phones hear about the delete.
func (s *Store) DeleteAppointment(ctx context.Context, userID, babyID, id string, at time.Time) (Appointment, error) {
	if err := s.access(ctx, userID, babyID, true); err != nil {
		return Appointment{}, err
	}
	if err := s.exec(ctx, `
		UPDATE appointments
		SET title = '', with_whom = '', place = '', notes = '', visit_notes = '',
			deleted_at = ?, updated_at = ?, change_no = nextval('change_seq')
		WHERE id = ? AND baby_id = ? AND deleted_at IS NULL AND updated_at <= ?`, at.UTC(), at.UTC(), id, babyID, at.UTC()); err != nil {
		return Appointment{}, err
	}
	return s.getAppointment(ctx, babyID, id)
}

// AppointmentsSince returns the baby's changes after the sync token, deletions included.
func (s *Store) AppointmentsSince(ctx context.Context, userID, babyID string, since int64) ([]Appointment, int64, error) {
	if err := s.access(ctx, userID, babyID, false); err != nil {
		return nil, 0, err
	}
	list, err := s.queryAppointments(ctx, `baby_id = ? AND change_no > ? ORDER BY change_no`, babyID, since)
	if err != nil {
		return nil, 0, err
	}
	next := since
	if len(list) > 0 {
		next = list[len(list)-1].ChangeNo
	}
	return list, next, nil
}

func (s *Store) getAppointment(ctx context.Context, babyID, id string) (Appointment, error) {
	list, err := s.queryAppointments(ctx, `baby_id = ? AND id = ?`, babyID, id)
	if err != nil {
		return Appointment{}, err
	}
	if len(list) == 0 {
		return Appointment{}, ErrNotFound
	}
	return list[0], nil
}

func (s *Store) queryAppointments(ctx context.Context, where string, args ...any) ([]Appointment, error) {
	rows, err := s.db.QueryContext(ctx, `
		SELECT id, baby_id, kind, title, start_utc, with_whom, place, notes, visit_notes, updated_at, deleted_at, change_no
		FROM appointments WHERE `+where, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Appointment
	for rows.Next() {
		var a Appointment
		var id, baby dbID
		var deleted sql.NullTime
		if err := rows.Scan(&id, &baby, &a.Kind, &a.Title, &a.StartUTC, &a.With, &a.Place, &a.Notes, &a.VisitNotes,
			&a.UpdatedAt, &deleted, &a.ChangeNo); err != nil {
			return nil, err
		}
		a.ID, a.BabyID = string(id), string(baby)
		if deleted.Valid {
			a.DeletedAt = &deleted.Time
		}
		out = append(out, a)
	}
	return out, rows.Err()
}
