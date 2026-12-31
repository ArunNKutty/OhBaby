package store

import (
	"context"
	"path/filepath"
	"testing"
	"time"
)

func TestBackupRestores(t *testing.T) {
	ctx := context.Background()
	open := func() *Store {
		s, err := Open(filepath.Join(t.TempDir(), "a.duckdb"))
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _ = s.Close() })
		return s
	}
	from := open()
	user, baby := "00000000-0000-4000-8000-000000000001", "00000000-0000-4000-9000-000000000001"
	if err := from.CreateUser(ctx, user, "a@example.invalid", "g1"); err != nil {
		t.Fatal(err)
	}
	if _, err := from.CreateBaby(ctx, user, baby, "O'Neil", nil); err != nil {
		t.Fatal(err)
	}
	now := time.Now().UTC().Truncate(time.Second)
	entry := Entry{ID: "00000000-0000-4000-a000-000000000001", BabyID: baby, Type: "formula",
		StartUTC: now, EndUTC: now, AmountMl: 90, Notes: "a'b\nc", UpdatedAt: now}
	saved, err := from.UpsertEntry(ctx, user, entry, nil)
	if err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join(t.TempDir(), "backup")
	if err := from.Backup(ctx, dir); err != nil {
		t.Fatal(err)
	}

	to := open()
	if err := to.Restore(ctx, dir); err != nil {
		t.Fatal(err)
	}
	list, _, err := to.EntriesSince(ctx, user, baby, 0)
	if err != nil || len(list) != 1 || list[0].Notes != entry.Notes || list[0].AmountMl != 90 || !list[0].StartUTC.Equal(now) {
		t.Fatalf("restored %+v, %v", list, err)
	}
	// A change after the restore is newer than everything restored.
	entry.ID = "00000000-0000-4000-a000-000000000002"
	after, err := to.UpsertEntry(ctx, user, entry, nil)
	if err != nil || after.ChangeNo <= saved.ChangeNo {
		t.Fatalf("change %d is not after %d: %v", after.ChangeNo, saved.ChangeNo, err)
	}
	if err := to.Restore(ctx, dir); err == nil {
		t.Fatal("restored over accounts")
	}
}
