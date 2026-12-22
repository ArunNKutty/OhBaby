package httpapi

import (
	"errors"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/ArunNKutty/Baby-Feed-Tracker/server/internal/store"
)

var appointmentKinds = map[string]bool{
	"checkup": true, "vaccination": true, "doctor": true, "specialist": true, "hearing": true, "other": true,
}

func (s *Server) listAppointments(w http.ResponseWriter, r *http.Request) {
	userID, _ := s.userID(r)
	babyID := r.PathValue("id")
	if !validUUID(babyID) {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_baby"})
		return
	}
	since, err := parseInt(r.URL.Query().Get("since"))
	if err != nil || since < 0 {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_since"})
		return
	}
	list, next, err := s.store.AppointmentsSince(r.Context(), userID, babyID, since)
	if err != nil {
		writeStoreError(w, err, "list_failed")
		return
	}
	out := make([]map[string]any, 0, len(list))
	for _, a := range list {
		out = append(out, appointmentJSON(a))
	}
	writeJSON(w, http.StatusOK, map[string]any{"appointments": out, "sync_token": next})
}

func (s *Server) putAppointment(w http.ResponseWriter, r *http.Request) {
	userID, _ := s.userID(r)
	babyID, id := r.PathValue("id"), r.PathValue("appointmentId")
	if !validUUID(babyID) || !validUUID(id) {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_id"})
		return
	}
	var body appointmentIn
	if err := readJSON(r, &body); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_appointment"})
		return
	}
	a, err := body.toAppointment(babyID, id)
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
		return
	}
	fields, err := fieldList(body.Fields)
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
		return
	}
	for i, f := range fields {
		if f == "with" {
			fields[i] = "with_whom"
		}
	}
	saved, err := s.store.UpsertAppointment(r.Context(), userID, a, fields)
	if err != nil {
		writeStoreError(w, err, "save_failed")
		return
	}
	writeJSON(w, http.StatusOK, appointmentJSON(saved))
}

// deleteAppointment takes ?at=, the time the user deleted it. The delete wins
// over earlier changes the server has, as the last change to arrive does.
func (s *Server) deleteAppointment(w http.ResponseWriter, r *http.Request) {
	userID, _ := s.userID(r)
	babyID, id := r.PathValue("id"), r.PathValue("appointmentId")
	if !validUUID(babyID) || !validUUID(id) {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_id"})
		return
	}
	at, err := time.Parse(time.RFC3339, r.URL.Query().Get("at"))
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_time"})
		return
	}
	left, err := s.store.DeleteAppointment(r.Context(), userID, babyID, id, at)
	if err != nil {
		writeStoreError(w, err, "delete_failed")
		return
	}
	writeJSON(w, http.StatusOK, appointmentJSON(left))
}

func writeStoreError(w http.ResponseWriter, err error, fallback string) {
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeJSON(w, http.StatusNotFound, map[string]string{"error": "not_found"})
	case errors.Is(err, store.ErrConflict):
		writeJSON(w, http.StatusConflict, map[string]string{"error": "conflict"})
	case errors.Is(err, store.ErrInvalidField):
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_fields"})
	case errors.Is(err, store.ErrForbidden):
		writeJSON(w, http.StatusForbidden, map[string]string{"error": "view_only"})
	default:
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": fallback})
	}
}

type appointmentIn struct {
	Kind       string `json:"kind"`
	Title      string `json:"title"`
	Start      string `json:"start_utc"`
	With       string `json:"with"`
	Place      string `json:"place"`
	Notes      string `json:"notes"`
	VisitNotes string `json:"visit_notes"`
	UpdatedAt  string `json:"updated_at"`

	// Fields, when sent, are the only ones this edit changed.
	Fields *[]string `json:"fields"`
}

// toAppointment checks the same limits as the app's form, counted in Unicode code points.
func (in appointmentIn) toAppointment(babyID, id string) (store.Appointment, error) {
	if !appointmentKinds[in.Kind] {
		return store.Appointment{}, errors.New("invalid_kind")
	}
	start, err := time.Parse(time.RFC3339, in.Start)
	if err != nil {
		return store.Appointment{}, errors.New("invalid_time")
	}
	updated, err := time.Parse(time.RFC3339, in.UpdatedAt)
	if err != nil {
		return store.Appointment{}, errors.New("invalid_time")
	}
	a := store.Appointment{
		ID: id, BabyID: babyID, Kind: in.Kind, StartUTC: start, UpdatedAt: updated,
		Title: strings.TrimSpace(in.Title), With: strings.TrimSpace(in.With), Place: strings.TrimSpace(in.Place),
		Notes: strings.TrimSpace(in.Notes), VisitNotes: strings.TrimSpace(in.VisitNotes),
	}
	if a.Title == "" {
		return store.Appointment{}, errors.New("title_required")
	}
	for _, short := range []string{a.Title, a.With, a.Place} {
		if utf8.RuneCountInString(short) > 120 {
			return store.Appointment{}, errors.New("text_too_long")
		}
	}
	for _, long := range []string{a.Notes, a.VisitNotes} {
		if utf8.RuneCountInString(long) > 4000 {
			return store.Appointment{}, errors.New("text_too_long")
		}
	}
	return a, nil
}

func appointmentJSON(a store.Appointment) map[string]any {
	return map[string]any{
		"id":          a.ID,
		"kind":        a.Kind,
		"title":       a.Title,
		"start_utc":   a.StartUTC.UTC().Format(time.RFC3339),
		"with":        a.With,
		"place":       a.Place,
		"notes":       a.Notes,
		"visit_notes": a.VisitNotes,
		"updated_at":  a.UpdatedAt.UTC().Format(time.RFC3339Nano),
		"deleted":     a.DeletedAt != nil,
	}
}
