package httpapi

import (
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"testing"
)

// appointmentBody is a valid appointment; extra fields such as `,"title":"x"`
// come last, so they win.
func appointmentBody(updatedAt, extra string) []byte {
	return []byte(`{"kind":"checkup","title":"Check-up","start_utc":"2026-12-16T09:30:00Z","updated_at":"` + updatedAt + `"` + extra + `}`)
}

func TestAppointments(t *testing.T) {
	srv, st := newTestServer(t)
	const (
		baby  = "66666666-6666-4666-8666-666666666666"
		other = "67676767-6767-4676-8676-676767676767"
		id    = "77777777-7777-4777-8777-777777777777"
	)
	token := newFamily(t, srv, st, "55555555-5555-4555-8555-555555555555", baby)
	stranger := newFamily(t, srv, st, "56565656-5656-4565-8565-565656565656", other)
	base := "/v1/babies/" + baby + "/appointments"
	type page struct {
		Appointments []map[string]any `json:"appointments"`
		SyncToken    int64            `json:"sync_token"`
	}
	list := func(since string) page {
		t.Helper()
		rr := do(srv, http.MethodGet, base+since, token, nil)
		var p page
		if err := json.Unmarshal(rr.Body.Bytes(), &p); err != nil || rr.Code != http.StatusOK {
			t.Fatalf("list: %d %s", rr.Code, rr.Body.String())
		}
		return p
	}
	put := func(token, path string, body []byte, want int) map[string]any {
		t.Helper()
		rr := do(srv, http.MethodPut, path, token, body)
		if rr.Code != want {
			t.Fatalf("put: got %d want %d: %s", rr.Code, want, rr.Body.String())
		}
		var got map[string]any
		_ = json.Unmarshal(rr.Body.Bytes(), &got)
		return got
	}

	got := put(token, base+"/"+id, appointmentBody("2026-12-13T10:00:00.250Z",
		`,"title":" 2-month check-up ","with":"Dr Patel","place":"Riverside clinic","notes":"Ask; isn't it late?","visit_notes":"Fine"`), http.StatusOK)
	for k, want := range map[string]any{
		"kind": "checkup", "title": "2-month check-up", "start_utc": "2026-12-16T09:30:00Z", "with": "Dr Patel",
		"place": "Riverside clinic", "notes": "Ask; isn't it late?", "visit_notes": "Fine",
		"updated_at": "2026-12-13T10:00:00.25Z", "deleted": false,
	} {
		if got[k] != want {
			t.Errorf("%s = %#v, want %#v", k, got[k], want)
		}
	}
	first := list("")
	if len(first.Appointments) != 1 || first.SyncToken == 0 {
		t.Fatalf("list: %+v", first)
	}

	// The change that arrives last wins, whatever time the phone gave it.
	if got := put(token, base+"/"+id, appointmentBody("2026-12-12T10:00:00Z", `,"title":"Old"`), http.StatusOK); got["title"] != "Old" {
		t.Errorf("later change lost: %v", got["title"])
	}
	put(token, base+"/"+id, appointmentBody("2026-12-13T11:00:00Z", `,"title":"Moved","with":"Dr Patel","place":"Clinic","notes":"Ask","visit_notes":"Fine"`), http.StatusOK)

	// Another family can neither read, change, delete nor take over the id.
	if rr := do(srv, http.MethodGet, base, stranger, nil); rr.Code != http.StatusNotFound {
		t.Errorf("stranger read: %d", rr.Code)
	}
	put(stranger, base+"/"+id, appointmentBody("2026-12-14T10:00:00Z", ""), http.StatusNotFound)
	put(stranger, "/v1/babies/"+other+"/appointments/"+id, appointmentBody("2026-12-14T10:00:00Z", ""), http.StatusConflict)
	if rr := do(srv, http.MethodDelete, base+"/"+id+"?at=2026-12-14T10:00:00Z", stranger, nil); rr.Code != http.StatusNotFound {
		t.Errorf("stranger delete: %d", rr.Code)
	}
	if p := list(""); p.Appointments[0]["title"] != "Moved" || p.Appointments[0]["deleted"] != false {
		t.Errorf("changed by a stranger: %v", p.Appointments[0])
	}

	if rr := do(srv, http.MethodDelete, base+"/"+id, token, nil); rr.Code != http.StatusBadRequest {
		t.Errorf("delete without a time: %d", rr.Code)
	}

	// A delete wins even when its time is before the last change, reaches other
	// devices through the sync token, and can be retried.
	before := list("").SyncToken
	for i := 0; i < 2; i++ {
		if rr := do(srv, http.MethodDelete, base+"/"+id+"?at=2026-12-13T10:59:59Z", token, nil); rr.Code != http.StatusOK || !strings.Contains(rr.Body.String(), `"deleted":true`) {
			t.Fatalf("delete %d: %d %s", i, rr.Code, rr.Body.String())
		}
	}
	gone := list("?since=" + fmt.Sprint(before))
	if len(gone.Appointments) != 1 || gone.Appointments[0]["deleted"] != true || gone.SyncToken <= before {
		t.Fatalf("tombstone: %+v", gone)
	}
	for _, text := range []string{"title", "with", "place", "notes", "visit_notes"} {
		if gone.Appointments[0][text] != "" {
			t.Errorf("deleted appointment still has its %s: %v", text, gone.Appointments[0][text])
		}
	}
	if p := list("?since=" + fmt.Sprint(gone.SyncToken)); len(p.Appointments) != 0 || p.SyncToken != gone.SyncToken {
		t.Fatalf("nothing new: %+v", p)
	}
}

func TestAppointmentValidation(t *testing.T) {
	srv, st := newTestServer(t)
	baby := "66666666-6666-4666-8666-666666666666"
	token := newFamily(t, srv, st, "55555555-5555-4555-8555-555555555555", baby)
	path := "/v1/babies/" + baby + "/appointments/77777777-7777-4777-8777-777777777777"
	const at = "2026-12-13T10:00:00Z"
	cases := []struct{ extra, want string }{
		{`,"kind":"party"`, "invalid_kind"},
		{`,"title":"  "`, "title_required"},
		{`,"start_utc":"16 December"`, "invalid_time"},
		{`,"updated_at":""`, "invalid_time"},
		{`,"title":"` + strings.Repeat("é", 121) + `"`, "text_too_long"},
		{`,"visit_notes":"` + strings.Repeat("a", 4001) + `"`, "text_too_long"},
	}
	for _, c := range cases {
		rr := do(srv, http.MethodPut, path, token, appointmentBody(at, c.extra))
		if rr.Code != http.StatusBadRequest || !strings.Contains(rr.Body.String(), c.want) {
			t.Errorf("%s: got %d %s", c.want, rr.Code, rr.Body.String())
		}
	}
	// The limits count code points, not bytes.
	if rr := do(srv, http.MethodPut, path, token, appointmentBody(at, `,"title":"`+strings.Repeat("é", 120)+`"`)); rr.Code != http.StatusOK {
		t.Errorf("120 accented letters: %d %s", rr.Code, rr.Body.String())
	}
}

// Two people edit different fields of one appointment: both edits are kept.
func TestAppointmentFieldMerge(t *testing.T) {
	srv, st := newTestServer(t)
	const (
		baby = "66666666-6666-4666-8666-666666666666"
		id   = "77777777-7777-4777-8777-777777777777"
	)
	token := newFamily(t, srv, st, "55555555-5555-4555-8555-555555555555", baby)
	path := "/v1/babies/" + baby + "/appointments/" + id
	put := func(body []byte, want int) map[string]any {
		t.Helper()
		rr := do(srv, http.MethodPut, path, token, body)
		if rr.Code != want {
			t.Fatalf("put: got %d want %d: %s", rr.Code, want, rr.Body.String())
		}
		var got map[string]any
		_ = json.Unmarshal(rr.Body.Bytes(), &got)
		return got
	}
	put(appointmentBody("2026-12-13T10:00:00Z", `,"with":"Dr Patel","notes":"Ask"`), http.StatusOK)
	// Phone A moves it to another place; phone B, which still had the old
	// version, fills in what was said.
	put(appointmentBody("2026-12-13T11:00:00Z", `,"with":"Dr Patel","place":"Clinic","notes":"Ask","fields":["place"]`), http.StatusOK)
	got := put(appointmentBody("2026-12-13T10:30:00Z", `,"with":"Dr Lee","notes":"Ask","visit_notes":"All fine","fields":["visit_notes","with"]`), http.StatusOK)
	for k, want := range map[string]any{"place": "Clinic", "visit_notes": "All fine", "with": "Dr Lee", "notes": "Ask"} {
		if got[k] != want {
			t.Errorf("%s = %#v, want %#v", k, got[k], want)
		}
	}
	put(appointmentBody("2026-12-13T12:00:00Z", `,"fields":["created_by"]`), http.StatusBadRequest)
	put(appointmentBody("2026-12-13T12:00:00Z", `,"fields":[]`), http.StatusBadRequest)

	// An edit that arrives after the delete does not bring it back.
	if rr := do(srv, http.MethodDelete, path+"?at=2026-12-13T12:00:00Z", token, nil); rr.Code != http.StatusOK {
		t.Fatalf("delete: %d", rr.Code)
	}
	if got := put(appointmentBody("2026-12-13T13:00:00Z", `,"notes":"Late","fields":["notes"]`), http.StatusOK); got["deleted"] != true || got["notes"] != "" {
		t.Errorf("edit brought back a deleted appointment: %v", got)
	}
}
