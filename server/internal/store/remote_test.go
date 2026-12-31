package store

import (
	"fmt"
	"os"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"
)

// Production talks to DuckDB over Quack, which accepts and returns less than a
// local file does. Run with scripts/test-remote-db.sh.
func TestRemoteBabyData(t *testing.T) {
	uri := os.Getenv("OHBABY_TEST_QUACK")
	if uri == "" {
		t.Skip("OHBABY_TEST_QUACK is not set")
	}
	db, err := OpenRemote(uri, os.Getenv("DUCKDB_QUACK_TOKEN"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := t.Context()
	user, baby, id := uuid.NewString(), uuid.NewString(), uuid.NewString()
	if err := db.CreateUser(ctx, user, user+"@example.com", user); err != nil {
		t.Fatal(err)
	}
	birth := "2026-09-01"
	if _, err := db.CreateBaby(ctx, user, baby, "Ada", &birth); err != nil {
		t.Fatal(err)
	}
	if _, err := db.ListBabies(ctx, user); err != nil {
		t.Fatal(err)
	}

	photo := strings.Repeat("abcd", 500_000)
	version, err := db.SetPhoto(ctx, user, baby, &photo)
	if err != nil {
		t.Fatalf("save photo: %v", err)
	}
	if got, v, err := db.Photo(ctx, user, baby, 0); err != nil || got == nil || *got != photo || v != version {
		t.Fatalf("photo: %d %v", v, err)
	}
	if got, _, err := db.Photo(ctx, user, baby, version); err != nil || got != nil {
		t.Fatalf("unchanged photo was sent again: %v", err)
	}
	if _, err := db.SetPhoto(ctx, user, baby, nil); err != nil {
		t.Fatalf("remove photo: %v", err)
	}

	at := time.Date(2026, 12, 18, 19, 0, 0, 0, time.UTC)
	entry, err := db.UpsertEntry(ctx, user, Entry{ID: uuid.NewString(), BabyID: baby, Type: "formula", StartUTC: at, EndUTC: at, OffsetMin: 60, AmountMl: 90, UpdatedAt: at}, nil)
	if err != nil {
		t.Fatal(err)
	}
	if !entry.StartUTC.Equal(at) {
		t.Fatalf("entry start: %v, want %v", entry.StartUTC, at)
	}
	// An edit of one field keeps the others, and takes a newer change number.
	edit := entry
	edit.AmountMl, edit.Notes = 1, "spat up"
	merged, err := db.UpsertEntry(ctx, user, edit, []string{"notes"})
	if err != nil || merged.AmountMl != 90 || merged.Notes != "spat up" || merged.ChangeNo <= entry.ChangeNo {
		t.Fatalf("merge entry: %+v %v", merged, err)
	}
	if gone, err := db.DeleteEntry(ctx, user, baby, entry.ID, at); err != nil || gone.DeletedAt == nil {
		t.Fatalf("delete entry: %+v %v", gone, err)
	}

	saved, err := db.UpsertAppointment(ctx, user, Appointment{ID: id, BabyID: baby, Kind: "checkup", Title: "Check-up", StartUTC: at, Notes: "it's; fine?", UpdatedAt: at}, nil)
	if err != nil {
		t.Fatalf("save appointment: %v", err)
	}
	if !saved.StartUTC.Equal(at) || saved.Notes != "it's; fine?" {
		t.Fatalf("saved: %+v", saved)
	}
	list, next, err := db.AppointmentsSince(ctx, user, baby, 0)
	if err != nil || len(list) != 1 || next == 0 {
		t.Fatalf("list appointments: %v %d %v", list, next, err)
	}
	deleted, err := db.DeleteAppointment(ctx, user, baby, id, at.Add(time.Minute))
	if err != nil || deleted.DeletedAt == nil {
		t.Fatalf("delete appointment: %+v %v", deleted, err)
	}
}

// A transaction goes to the Quack server as one script. A script that fails
// half way must leave nothing behind, and the server must take the next one.
func TestRemoteFailedTransaction(t *testing.T) {
	uri := os.Getenv("OHBABY_TEST_QUACK")
	if uri == "" {
		t.Skip("OHBABY_TEST_QUACK is not set")
	}
	db, err := OpenRemote(uri, os.Getenv("DUCKDB_QUACK_TOKEN"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := t.Context()
	table := "tx_probe_" + fmt.Sprint(time.Now().UnixNano())
	if _, err := db.db.ExecContext(ctx, `CREATE TABLE `+table+` (id INTEGER PRIMARY KEY)`); err != nil {
		t.Fatal(err)
	}
	defer db.db.ExecContext(ctx, `DROP TABLE `+table)
	count := func() int {
		var n int
		if err := db.db.QueryRowContext(ctx, `SELECT count(*) FROM `+table).Scan(&n); err != nil {
			t.Fatalf("count: %v", err)
		}
		return n
	}
	for i := 0; i < 20; i++ {
		second := `INSERT INTO ` + table + ` VALUES (1)` // same key twice
		if i%2 == 1 {
			second = `INSERT INTO no_such_table VALUES (1)`
		}
		tx, err := db.db.BeginTx(ctx, nil)
		if err != nil {
			t.Fatal(err)
		}
		_, _ = tx.ExecContext(ctx, `INSERT INTO `+table+` VALUES (1)`)
		_, _ = tx.ExecContext(ctx, second)
		if err := tx.Commit(); err == nil {
			t.Fatalf("round %d: a failing transaction was committed", i)
		}
		if n := count(); n != 0 {
			t.Fatalf("round %d: %d rows left by a failed transaction", i, n)
		}
	}
	tx, _ := db.db.BeginTx(ctx, nil)
	_, _ = tx.ExecContext(ctx, `INSERT INTO `+table+` VALUES (1)`)
	if err := tx.Commit(); err != nil {
		t.Fatalf("good transaction after failed ones: %v", err)
	}
	if n := count(); n != 1 {
		t.Fatalf("rows after a good transaction: %d", n)
	}
}

// Two API instances save to the same baby at once. Each save must land, with
// its own change number.
func TestRemoteConcurrentChanges(t *testing.T) {
	uri := os.Getenv("OHBABY_TEST_QUACK")
	if uri == "" {
		t.Skip("OHBABY_TEST_QUACK is not set")
	}
	stores := make([]*Store, 2)
	for i := range stores {
		db, err := OpenRemote(uri, os.Getenv("DUCKDB_QUACK_TOKEN"))
		if err != nil {
			t.Fatal(err)
		}
		defer db.Close()
		stores[i] = db
	}
	ctx := t.Context()
	user, baby := uuid.NewString(), uuid.NewString()
	if err := stores[0].CreateUser(ctx, user, user+"@example.com", user); err != nil {
		t.Fatal(err)
	}
	if _, err := stores[0].CreateBaby(ctx, user, baby, "Ada", nil); err != nil {
		t.Fatal(err)
	}
	at := time.Date(2026, 12, 18, 19, 0, 0, 0, time.UTC)
	const each = 15
	var mu sync.Mutex
	seen := map[int64]bool{}
	var wg sync.WaitGroup
	errs := make(chan error, len(stores)*each)
	for _, db := range stores {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for i := 0; i < each; i++ {
				e, err := db.UpsertEntry(ctx, user, Entry{ID: uuid.NewString(), BabyID: baby, Type: "formula", StartUTC: at, EndUTC: at, AmountMl: 90, UpdatedAt: at}, nil)
				if err != nil {
					errs <- err
					return
				}
				mu.Lock()
				if seen[e.ChangeNo] {
					errs <- fmt.Errorf("change number %d was given twice", e.ChangeNo)
				}
				seen[e.ChangeNo] = true
				mu.Unlock()
			}
		}()
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		t.Fatal(err)
	}
	if len(seen) != len(stores)*each {
		t.Fatalf("%d changes saved, want %d", len(seen), len(stores)*each)
	}
}

func TestRemoteInterest(t *testing.T) {
	uri := os.Getenv("OHBABY_TEST_QUACK")
	if uri == "" {
		t.Skip("OHBABY_TEST_QUACK is not set")
	}
	db, err := OpenRemote(uri, os.Getenv("DUCKDB_QUACK_TOKEN"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	user := uuid.NewString()
	if err := db.CreateUser(t.Context(), user, user+"@example.com", user); err != nil {
		t.Fatal(err)
	}
	if err := db.SaveInterest(t.Context(), user); err != nil {
		t.Fatal(err)
	}
	if got, err := db.InterestedEmails(t.Context()); err != nil || !slices.Contains(got, user+"@example.com") {
		t.Fatalf("interested: %v %v", got, err)
	}
}

// A copy taken over Quack restores, and the server itself may not touch files.
func TestRemoteBackupAndLock(t *testing.T) {
	uri := os.Getenv("OHBABY_TEST_QUACK")
	if uri == "" {
		t.Skip("OHBABY_TEST_QUACK is not set")
	}
	db, err := OpenRemote(uri, os.Getenv("DUCKDB_QUACK_TOKEN"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := t.Context()
	user := uuid.NewString()
	if err := db.CreateUser(ctx, user, user+"@example.com", user); err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	if err := db.Backup(ctx, dir); err != nil {
		t.Fatal(err)
	}
	to, err := Open(dir + "/restored.duckdb")
	if err != nil {
		t.Fatal(err)
	}
	defer to.Close()
	if err := to.Restore(ctx, dir); err != nil {
		t.Fatal(err)
	}
	if got, err := to.GetUser(ctx, user); err != nil || got.Email != user+"@example.com" {
		t.Fatalf("restored user: %+v %v", got, err)
	}
	for _, q := range []string{`SELECT content FROM read_text('/etc/hostname')`, `SET enable_external_access = true`} {
		if _, err := db.db.ExecContext(ctx, q); err == nil {
			t.Fatalf("the server allowed %s", q)
		}
	}
}
