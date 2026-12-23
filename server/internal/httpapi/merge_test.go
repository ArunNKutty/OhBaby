package httpapi

import (
	"encoding/json"
	"net/http"
	"testing"
)

// Two people edit different fields of one entry: both edits are kept.
func TestEntryFieldMerge(t *testing.T) {
	srv, st := newTestServer(t)
	const (
		baby = "66666666-6666-4666-8666-666666666666"
		id   = "77777777-7777-4777-8777-777777777777"
	)
	token := newFamily(t, srv, st, "55555555-5555-4555-8555-555555555555", baby)
	path := "/v1/babies/" + baby + "/entries/" + id
	put := func(body string, want int) map[string]any {
		t.Helper()
		rr := do(srv, http.MethodPut, path, token, []byte(body))
		if rr.Code != want {
			t.Fatalf("put: got %d want %d: %s", rr.Code, want, rr.Body.String())
		}
		var got map[string]any
		_ = json.Unmarshal(rr.Body.Bytes(), &got)
		return got
	}
	const at = `"start_utc":"2026-12-13T10:00:00Z","end_utc":"2026-12-13T10:00:00Z","utc_offset_min":0`
	put(`{"type":"formula",`+at+`,"amount_ml":90,"notes":"","updated_at":"2026-12-13T10:00:00Z"}`, http.StatusOK)

	// Phone A changes the amount. Phone B, whose clock is behind and which never
	// saw that, adds a note: its old amount must not come back.
	put(`{"type":"formula",`+at+`,"amount_ml":120,"notes":"","updated_at":"2026-12-13T10:05:00Z","fields":["amount_ml"]}`, http.StatusOK)
	got := put(`{"type":"formula",`+at+`,"amount_ml":90,"notes":"Spat up","updated_at":"2026-12-13T09:00:00Z","fields":["notes"]}`, http.StatusOK)
	if got["amount_ml"] != float64(120) || got["notes"] != "Spat up" {
		t.Fatalf("merge: %v", got)
	}

	// Same field: the edit that arrives last wins, whatever its time.
	if got := put(`{"type":"formula",`+at+`,"amount_ml":60,"updated_at":"2026-12-01T00:00:00Z","fields":["amount_ml"]}`, http.StatusOK); got["amount_ml"] != float64(60) || got["notes"] != "Spat up" {
		t.Fatalf("same field: %v", got)
	}

	// Someone changed the type meanwhile: fields of the old type mean nothing,
	// so the later edit replaces the whole entry.
	put(`{"type":"diaper",`+at+`,"diaper":"wet","updated_at":"2026-12-13T11:00:00Z"}`, http.StatusOK)
	if got := put(`{"type":"formula",`+at+`,"amount_ml":70,"notes":"x","updated_at":"2026-12-13T11:01:00Z","fields":["amount_ml"]}`, http.StatusOK); got["type"] != "formula" || got["amount_ml"] != float64(70) || got["diaper"] != nil {
		t.Fatalf("type changed meanwhile: %v", got)
	}

	put(`{"type":"formula",`+at+`,"amount_ml":70,"updated_at":"2026-12-13T11:00:00Z","fields":["created_by"]}`, http.StatusBadRequest)
	put(`{"type":"formula",`+at+`,"amount_ml":70,"updated_at":"2026-12-13T11:00:00Z","fields":[]}`, http.StatusBadRequest)

	// An edit that arrives after the delete does not bring the entry back.
	if rr := do(srv, http.MethodDelete, path, token, nil); rr.Code != http.StatusOK {
		t.Fatalf("delete: %d", rr.Code)
	}
	for _, body := range []string{
		`{"type":"formula",` + at + `,"amount_ml":80,"updated_at":"2030-01-01T00:00:00Z","fields":["amount_ml"]}`,
		`{"type":"formula",` + at + `,"amount_ml":80,"updated_at":"2030-01-01T00:00:00Z"}`,
	} {
		if got := put(body, http.StatusOK); got["deleted_at"] == nil {
			t.Fatalf("edit brought back a deleted entry: %v", got)
		}
	}
}
