package httpapi

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"

	"github.com/ArunNKutty/Baby-Feed-Tracker/server/internal/store"
)

func TestFamilyInvite(t *testing.T) {
	s, db := newTestServer(t)
	baby := newID()
	owner := newFamily(t, s, db, newID(), baby)
	viewer := newFamily(t, s, db, newID(), newID())
	editorBaby := newID()
	editor := newFamily(t, s, db, newID(), editorBaby)
	path := "/v1/babies/" + baby
	call := func(method, route, token, body string, status int) string {
		t.Helper()
		r := do(s, method, route, token, []byte(body))
		if r.Code != status {
			t.Fatalf("%s %s: expected %d, got %d %s", method, route, status, r.Code, r.Body.String())
		}
		return r.Body.String()
	}
	invites := path + "/invites"
	const accept = "/v1/invites/accept"
	const body = `{"name":" Nisha ","relationship":"Nanny","can_edit":false}`
	call("POST", invites, "", body, 401)
	call("POST", invites, viewer, body, 404)
	call("GET", invites, viewer, "", 404)
	for _, bad := range []string{`{}`, strings.Replace(body, "Nisha", "", 1), strings.Replace(body, "Nanny", "Owner", 1)} {
		call("POST", invites, owner, bad, 400)
	}
	create := func(payload string) (string, string) {
		res := call("POST", invites, owner, payload, 200)
		var invite store.Invite
		if json.Unmarshal([]byte(res), &invite) != nil || len(invite.Code) != 22 || invite.Name != "Nisha" {
			t.Fatalf("invite: %s", res)
		}
		if !strings.Contains(call("GET", invites, owner, "", 200), invite.Code) {
			t.Fatal("pending invitation missing")
		}
		return fmt.Sprintf(`{"code":%q}`, invite.Code), invites + "/" + invite.ID
	}
	cancelled, cancel := create(body)
	call("DELETE", cancel, viewer, "", 404)
	call("DELETE", cancel, owner, "", 200)
	call("POST", accept, viewer, cancelled, 404)
	readOnly, remove := create(body)
	edit, _ := create(strings.Replace(body, "false", "true", 1))
	call("POST", accept, owner, readOnly, 404)
	call("POST", accept, "", readOnly, 401)
	call("POST", accept, viewer, readOnly, 200)
	call("POST", accept, viewer, readOnly, 200)
	call("POST", accept, editor, readOnly, 404)
	var joined store.SharedLog
	res := call("POST", accept, editor, edit, 200)
	if json.Unmarshal([]byte(res), &joined) != nil || joined.ID != baby || !joined.CanEdit {
		t.Fatalf("editor did not join the owner's baby: %s", res)
	}
	if strings.Contains(call("GET", invites, owner, "", 200), `"code"`) {
		t.Fatal("accepted invitations still pending")
	}
	if !strings.Contains(call("GET", "/v1/babies/"+editorBaby+"/invites", editor, "", 200), baby) ||
		strings.Contains(call("GET", "/v1/babies", editor, "", 200), baby) {
		t.Fatal("shared log must be separate from personal sync")
	}
	entry := path + "/entries/" + newID()
	const feed = `{"type":"formula","start_utc":"2026-10-12T12:00:00Z","end_utc":"2026-10-12T12:00:00Z","amount_ml":40,"updated_at":"2026-10-12T12:00:00Z"}`
	call("PUT", entry, viewer, feed, 404)
	call("PUT", entry, editor, feed, 200)
	if !strings.Contains(call("GET", path+"/entries", owner, "", 200), `"amount_ml":40`) {
		t.Fatal("owner could not see the editor's entry")
	}
	call("GET", "/v1/babies/"+editorBaby+"/entries", owner, "", 404)
	if !strings.Contains(call("GET", path+"/entries", viewer, "", 200), `"amount_ml":40`) {
		t.Fatal("viewer could not see the shared entry")
	}
	call("DELETE", entry, editor, "", 404)
	call("POST", invites, editor, body, 404)
	call("PATCH", path, editor, `{"name":"Renamed"}`, 404)
	call("DELETE", remove, editor, "", 404)
	call("DELETE", remove, owner, "", 200)
	call("GET", path+"/entries", viewer, "", 404)
	call("POST", accept, viewer, readOnly, 404)
	upgraded, _ := create(strings.Replace(body, "false", "true", 1))
	call("POST", accept, viewer, upgraded, 200)
	call("PUT", entry, viewer, feed, 200)
	call("DELETE", "/v1/me", owner, "", 204)
	call("GET", path+"/entries", viewer, "", 404)
	call("POST", accept, editor, edit, 404)
}
