package store

import (
	"errors"
	"path/filepath"
	"testing"

	"github.com/google/uuid"
)

func TestInviteExpiryAndConcurrentClaim(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "family.duckdb"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := t.Context()
	owner, baby := uuid.NewString(), uuid.NewString()
	a, b := uuid.NewString(), uuid.NewString()
	for _, id := range []string{owner, a, b} {
		if err := db.CreateUser(ctx, id, id+"@example.com", id); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := db.CreateBaby(ctx, owner, baby, "Ada", nil); err != nil {
		t.Fatal(err)
	}
	for _, code := range []string{"old", "new"} {
		if _, err := db.CreateInvite(ctx, owner, baby, Invite{Code: code, Name: "Sam", Relationship: "Partner"}); err != nil {
			t.Fatal(err)
		}
	}
	if err := db.exec(ctx, `UPDATE family_invites SET created_at = now() - INTERVAL '8 days' WHERE code = 'old'`); err != nil {
		t.Fatal(err)
	}
	if _, err := db.AcceptInvite(ctx, a, "old"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("expired invite: %v", err)
	}
	if invites, _, err := db.Family(ctx, owner, baby); err != nil || len(invites) != 1 || invites[0].Code != "new" {
		t.Fatalf("pending: %v, %v", invites, err)
	}
	results := make(chan error, 2)
	for _, user := range []string{a, b} {
		go func() {
			_, err := db.AcceptInvite(ctx, user, "new")
			results <- err
		}()
	}
	first, second := <-results, <-results
	if first != nil {
		first, second = second, first
	}
	if first != nil || !errors.Is(second, ErrNotFound) {
		t.Fatalf("expected one successful claim, got %v and %v", first, second)
	}
}

// The family sees who a member says they are, over what the inviter chose.
func TestFamilyShowsTheMembersOwnRelationship(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "family.duckdb"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := t.Context()
	owner, baby, guest := uuid.NewString(), uuid.NewString(), uuid.NewString()
	for _, id := range []string{owner, guest} {
		if err := db.CreateUser(ctx, id, id+"@example.com", id); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := db.CreateBaby(ctx, owner, baby, "Ada", nil); err != nil {
		t.Fatal(err)
	}
	if _, err := db.CreateInvite(ctx, owner, baby, Invite{Code: "code", Name: "Sam", Relationship: "Family friend"}); err != nil {
		t.Fatal(err)
	}
	shown := func(want string) {
		t.Helper()
		family, _, err := db.Family(ctx, owner, baby)
		if err != nil || len(family) != 1 || family[0].Relationship != want {
			t.Fatalf("want %q, got %v, %v", want, family, err)
		}
	}
	shown("Family friend")
	if _, err := db.AcceptInvite(ctx, guest, "code"); err != nil {
		t.Fatal(err)
	}
	if err := db.UpdateMembershipRelationship(ctx, guest, baby, "Godmother"); err != nil {
		t.Fatal(err)
	}
	shown("Godmother")
}

// Accepted invites from before members existed become members when the
// database is upgraded, and the upgrade can be repeated.
func TestMembersFromEarlierInvites(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "family.duckdb"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := t.Context()
	owner, baby, guest := uuid.NewString(), uuid.NewString(), uuid.NewString()
	for _, id := range []string{owner, guest} {
		if err := db.CreateUser(ctx, id, id+"@example.com", id); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := db.CreateBaby(ctx, owner, baby, "Ada", nil); err != nil {
		t.Fatal(err)
	}
	if _, err := db.CreateInvite(ctx, owner, baby, Invite{Code: "code", Name: "Sam", Relationship: "Partner", CanEdit: false}); err != nil {
		t.Fatal(err)
	}
	// The state before this version: accepted, but not a member. This guest
	// also joined a second family later, which the upgrade does not keep.
	if err := db.exec(ctx, `UPDATE family_invites SET accepted_by = ? WHERE code = 'code'`, guest); err != nil {
		t.Fatal(err)
	}
	second, other := uuid.NewString(), uuid.NewString()
	if err := db.CreateUser(ctx, other, other+"@example.com", other); err != nil {
		t.Fatal(err)
	}
	if _, err := db.CreateBaby(ctx, other, second, "Bea", nil); err != nil {
		t.Fatal(err)
	}
	if err := db.exec(ctx, `INSERT INTO family_invites (code, baby_id, name, relationship, can_edit, accepted_by, created_at)
		VALUES ('later', ?, 'Sam', 'Partner', TRUE, ?, now() + INTERVAL '1 day')`, second, guest); err != nil {
		t.Fatal(err)
	}
	if err := db.exec(ctx, `DELETE FROM schema_migrations WHERE version = 4`); err != nil {
		t.Fatal(err)
	}
	// Two people who accepted each other's invites stay on their own logs.
	a, b := uuid.NewString(), uuid.NewString()
	for _, p := range [][2]string{{a, b}, {b, a}} {
		if err := db.CreateUser(ctx, p[0], p[0]+"@example.com", p[0]); err != nil {
			t.Fatal(err)
		}
	}
	for _, p := range [][2]string{{a, b}, {b, a}} {
		id := uuid.NewString()
		if _, err := db.CreateBaby(ctx, p[0], id, "Cy", nil); err != nil {
			t.Fatal(err)
		}
		if err := db.exec(ctx, `INSERT INTO family_invites (code, baby_id, name, relationship, can_edit, accepted_by)
			VALUES (?, ?, 'P', 'Partner', TRUE, ?)`, id, id, p[1]); err != nil {
			t.Fatal(err)
		}
	}
	// The guest has a baby of their own with an invite still open.
	mine := uuid.NewString()
	if _, err := db.CreateBaby(ctx, guest, mine, "Dee", nil); err != nil {
		t.Fatal(err)
	}
	if _, err := db.CreateInvite(ctx, guest, mine, Invite{Code: "open", Name: "Lee", Relationship: "Partner"}); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 2; i++ {
		if err := db.migrate(ctx); err != nil {
			t.Fatalf("upgrade %d: %v", i, err)
		}
		list, err := db.ListBabies(ctx, guest)
		if err != nil || len(list) != 2 || list[0].ID != baby || list[0].Role != "partner" || list[0].CanEdit {
			t.Fatalf("upgrade %d: %+v %v", i, list, err)
		}
		if err := db.access(ctx, guest, baby, true); !errors.Is(err, ErrForbidden) {
			t.Fatalf("a viewer must not write: %v", err)
		}
		if err := db.exec(ctx, `DELETE FROM schema_migrations WHERE version = 4`); err != nil {
			t.Fatal(err)
		}
	}
	for _, user := range []string{a, b} {
		if list, err := db.ListBabies(ctx, user); err != nil || len(list) != 1 || list[0].Role != "owner" {
			t.Fatalf("mutual invites: %+v %v", list, err)
		}
	}
	// Only the invite that made a member is left, so nobody reads as joined
	// without access, and the second owner can invite that person again.
	var left int
	if err := db.db.QueryRowContext(ctx, `SELECT count(*) FROM family_invites WHERE code = 'open'`).Scan(&left); err != nil || left != 0 {
		t.Fatalf("the guest's open invite is left: %d %v", left, err)
	}
	if err := db.db.QueryRowContext(ctx, `SELECT count(*) FROM family_invites WHERE accepted_by IS NOT NULL`).Scan(&left); err != nil || left != 1 {
		t.Fatalf("accepted invites left: %d %v", left, err)
	}
	if err := db.access(ctx, owner, baby, true); err != nil {
		t.Fatalf("owner: %v", err)
	}
}
