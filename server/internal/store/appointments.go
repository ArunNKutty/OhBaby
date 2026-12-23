package store

import (
	"context"
	"database/sql"
	"strings"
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

// appointmentFields are the columns an edit can change.
var appointmentFields = []string{"kind", "title", "start_utc", "with_whom", "place", "notes", "visit_notes"}

// UpsertAppointment saves an appointment and returns what the server has then.
// With fields, an edit changes only those columns, so edits two people made to
// different fields are both kept; for the same field, the edit that arrives
// last wins. Without fields, the whole appointment is replaced. A deleted
// appointment stays deleted.
func (s *Store) UpsertAppointment(ctx context.Context, userID string, a Appointment, fields []string) (Appointment, error) {
	if err := onlyKnown(fields, appointmentFields); err != nil {
		return Appointment{}, err
	}
	if err := s.access(ctx, userID, a.BabyID, true); err != nil {
		return Appointment{}, err
	}
	found, err := s.queryAppointments(ctx, `id = ?`, a.ID)
	if err != nil {
		return Appointment{}, err
	}
	if len(found) > 0 && found[0].BabyID != a.BabyID {
		return Appointment{}, ErrConflict
	}
	values := map[string]any{
		"kind": a.Kind, "title": a.Title, "start_utc": a.StartUTC.UTC(), "with_whom": a.With,
		"place": a.Place, "notes": a.Notes, "visit_notes": a.VisitNotes,
	}
	var change stmt
	if len(found) == 0 {
		args := []any{a.ID, a.BabyID}
		for _, c := range appointmentFields {
			args = append(args, values[c])
		}
		change = stmt{`INSERT INTO appointments (id, baby_id, ` + strings.Join(appointmentFields, ", ") + `, created_by, updated_at, change_no)
			VALUES (?, ?, ` + strings.Repeat("?, ", len(appointmentFields)+2) + changeNo + `)
			ON CONFLICT (id) DO NOTHING`, append(args, userID, a.UpdatedAt.UTC(), a.BabyID)}
	} else {
		cols := fields
		if cols == nil {
			cols = appointmentFields
		}
		set, args := setColumns(cols, values)
		change = stmt{`UPDATE appointments SET ` + set + `, updated_at = ?, change_no = ` + changeNo + `
			WHERE id = ? AND deleted_at IS NULL`, append(args, a.UpdatedAt.UTC(), a.BabyID, a.ID)}
	}
	if err := s.writeChange(ctx, a.BabyID, change); err != nil {
		return Appointment{}, err
	}
	return s.getAppointment(ctx, a.BabyID, a.ID)
}

// DeleteAppointment deletes, whenever the other changes were made: like an
// edit, the delete that arrives last wins. It returns what is stored then. The
// row stays, without its texts, so that other phones hear about the delete.
func (s *Store) DeleteAppointment(ctx context.Context, userID, babyID, id string, at time.Time) (Appointment, error) {
	if err := s.access(ctx, userID, babyID, true); err != nil {
		return Appointment{}, err
	}
	if _, err := s.getAppointment(ctx, babyID, id); err != nil {
		return Appointment{}, err
	}
	if err := s.writeChange(ctx, babyID, stmt{`
		UPDATE appointments
		SET title = '', with_whom = '', place = '', notes = '', visit_notes = '',
			deleted_at = ?, updated_at = ?, change_no = ` + changeNo + `
		WHERE id = ? AND baby_id = ? AND deleted_at IS NULL`, []any{at.UTC(), at.UTC(), babyID, id, babyID}}); err != nil {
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
