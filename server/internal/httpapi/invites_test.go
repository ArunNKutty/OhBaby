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

	// Joining makes the person a member of the owner's baby.
	var joined store.Baby
	res := call("POST", accept, viewer, readOnly, 200)
	if json.Unmarshal([]byte(res), &joined) != nil || joined.ID != baby || joined.Role != "partner" || joined.CanEdit || joined.Name != "Bea" {
		t.Fatalf("viewer did not join the owner's baby: %s", res)
	}
	call("POST", accept, viewer, readOnly, 200) // A lost response is safe to repeat.
	call("POST", accept, editor, readOnly, 404)
	res = call("POST", accept, editor, edit, 200)
	if json.Unmarshal([]byte(res), &joined) != nil || joined.ID != baby || !joined.CanEdit {
		t.Fatalf("editor did not join the owner's baby: %s", res)
	}
	if strings.Contains(call("GET", invites, owner, "", 200), `"code"`) {
		t.Fatal("accepted invitations still pending")
	}

	// The team baby is the member's baby: it comes first in their list.
	for _, who := range []string{viewer, editor} {
		list := call("GET", "/v1/babies", who, "", 200)
		if !strings.HasPrefix(list, `{"babies":[{"id":"`+baby) || !strings.Contains(list, `"role":"partner"`) {
			t.Fatalf("team baby should come first: %s", list)
		}
	}

	// Nobody can be invited to a baby its owner has left for a family.
	call("POST", "/v1/babies/"+editorBaby+"/invites", editor, body, 404)

	// Members see who joined, but never a pending invite or a code.
	pending, _ := create(body)
	for _, who := range []string{viewer, editor} {
		got := call("GET", invites, who, "", 200)
		if strings.Contains(got, `"code"`) || !strings.Contains(got, `"role":"partner"`) || strings.Count(got, `"name":"Nisha"`) != 1 {
			t.Fatalf("member's family list: %s", got)
		}
	}
	call("POST", invites, viewer, body, 404)
	call("DELETE", remove, viewer, "", 404)

	// All the baby's data is shared: entries, appointments and the name.
	entry := path + "/entries/" + newID()
	appointment := path + "/appointments/" + newID()
	const feed = `{"type":"formula","start_utc":"2026-10-12T12:00:00Z","end_utc":"2026-10-12T12:00:00Z","amount_ml":40,"updated_at":"2026-10-12T12:00:00Z"}`
	const visit = `{"kind":"checkup","title":"Check-up","start_utc":"2026-12-16T09:30:00Z","updated_at":"2026-12-13T10:00:00Z"}`
	call("PUT", entry, editor, feed, 200)
	call("PUT", appointment, editor, visit, 200)
	for _, who := range []string{owner, viewer} {
		if !strings.Contains(call("GET", path+"/entries", who, "", 200), `"amount_ml":40`) ||
			!strings.Contains(call("GET", path+"/appointments", who, "", 200), `"title":"Check-up"`) {
			t.Fatal("a member could not see the editor's data")
		}
	}
	call("GET", "/v1/babies/"+editorBaby+"/entries", owner, "", 404)

	// A viewer may look, not change.
	call("PUT", path+"/entries/"+newID(), viewer, feed, 403)
	call("DELETE", entry, viewer, "", 403)
	call("PUT", appointment, viewer, visit, 403)
	call("DELETE", appointment+"?at=2026-12-14T10:00:00Z", viewer, "", 403)
	call("PATCH", path, viewer, `{"name":"Renamed"}`, 403)
	call("POST", "/v1/babies", viewer, `{"id":"`+baby+`","name":"Renamed"}`, 200)

	// An editor changes and deletes anything, but cannot invite.
	call("PATCH", path, editor, `{"name":"Bea B"}`, 200)
	if !strings.Contains(call("GET", "/v1/babies", viewer, "", 200), `"name":"Bea B"`) {
		t.Fatal("the rename did not reach the other member")
	}
	call("DELETE", entry, editor, "", 200)
	call("DELETE", appointment+"?at=2026-12-14T10:00:00Z", editor, "", 200)
	call("POST", invites, editor, body, 404)

	// The photo is shared too. Only those who can edit may change it.
	photo := path + "/photo"
	call("PUT", photo, viewer, `{"photo":"aGVsbG8="}`, 403)
	call("PUT", photo, editor, `{"photo":"not base64"}`, 400)
	call("PUT", photo, editor, `{"photo":"`+strings.Repeat("AAAA", 500_001)+`"}`, 400)
	call("PUT", photo, editor, `{"photo":"aGVsbG8="}`, 200)
	if got := call("GET", photo+"?have=0", viewer, "", 200); !strings.Contains(got, `"photo":"aGVsbG8="`) {
		t.Fatalf("viewer did not get the photo: %s", got)
	}
	call("GET", photo+"?have=0", newFamily(t, s, db, newID(), newID()), "", 404)

	// A person belongs to one family: another invite is refused until they leave.
	otherBaby := newID()
	owner2 := newFamily(t, s, db, newID(), otherBaby)
	otherInvite := call("POST", "/v1/babies/"+otherBaby+"/invites", owner2, body, 200)
	var other store.Invite
	_ = json.Unmarshal([]byte(otherInvite), &other)
	call("POST", accept, viewer, fmt.Sprintf(`{"code":%q}`, other.Code), 409)

	// Someone with members cannot join another family, so two people inviting
	// each other do not swap logs.
	var back store.Invite
	_ = json.Unmarshal([]byte(call("POST", "/v1/babies/"+otherBaby+"/invites", owner2, body, 200)), &back)
	call("POST", accept, owner, fmt.Sprintf(`{"code":%q}`, back.Code), 409)

	// Removing access ends it everywhere, and the link cannot be used again.
	call("DELETE", remove, owner, "", 200)
	call("GET", path+"/entries", viewer, "", 404)
	call("GET", path+"/appointments", viewer, "", 404)
	call("PUT", path+"/entries/"+newID(), viewer, feed, 404)
	if strings.HasPrefix(call("GET", "/v1/babies", viewer, "", 200), `{"babies":[{"id":"`+baby) {
		t.Fatal("removed member still lists the baby")
	}
	call("POST", accept, viewer, readOnly, 404)
	call("POST", accept, viewer, fmt.Sprintf(`{"code":%q}`, other.Code), 200)
	_ = pending

	// Deleting the owner's account ends everyone's access.
	call("DELETE", "/v1/me", owner, "", 204)
	call("GET", path+"/entries", editor, "", 404)
	call("POST", accept, editor, edit, 404)
}
