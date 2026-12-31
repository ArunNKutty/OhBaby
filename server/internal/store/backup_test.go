package store

import (
	"context"
	"os"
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
	if err := from.Backup(ctx, t.TempDir()); err == nil {
		t.Fatal("backed up a database with no accounts")
	}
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

	// A phone may have seen changes made after the backup was taken.
	later := saved.ChangeNo + 500

	to := open()
	// A restore that fails part way can be run again.
	users := filepath.Join(dir, "users.parquet")
	if err := os.Rename(users, users+".away"); err != nil {
		t.Fatal(err)
	}
	if err := to.Restore(ctx, dir); err == nil {
		t.Fatal("restored without the accounts")
	}
	if err := os.Rename(users+".away", users); err != nil {
		t.Fatal(err)
	}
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
	if err != nil || after.ChangeNo <= later {
		t.Fatalf("change %d is not after %d: %v", after.ChangeNo, later, err)
	}
	gone, err := to.DeleteEntry(ctx, user, baby, entry.ID, now)
	if err != nil || gone.Notes != "" || gone.Title != "" || gone.Value != "" || gone.Unit != "" {
		t.Fatalf("a delete kept its texts: %+v %v", gone, err)
	}
	if err := to.Restore(ctx, dir); err == nil {
		t.Fatal("restored over accounts")
	}
}
