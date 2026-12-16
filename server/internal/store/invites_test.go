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
