package store

import (
	"fmt"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"
)

// Changes saved at the same time as a pull must still reach it later: the pull
// never moves its token past a change that was still being saved.
func TestPullNeverSkipsAChange(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "t.duckdb"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := t.Context()
	user, baby := uuid.NewString(), uuid.NewString()
	if err := db.CreateUser(ctx, user, user+"@example.com", user); err != nil {
		t.Fatal(err)
	}
	if _, err := db.CreateBaby(ctx, user, baby, "Ada", nil); err != nil {
		t.Fatal(err)
	}
	const writers, each = 4, 15
	var wg sync.WaitGroup
	errs := make(chan error, writers)
	for w := 0; w < writers; w++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for i := 0; i < each; i++ {
				at := time.Now().UTC()
				if _, err := db.UpsertEntry(ctx, user, Entry{ID: uuid.NewString(), BabyID: baby, Type: "formula", StartUTC: at, EndUTC: at, AmountMl: 10, UpdatedAt: at}, nil); err != nil {
					errs <- fmt.Errorf("write: %w", err)
					return
				}
			}
		}()
	}
	done := make(chan struct{})
	go func() { wg.Wait(); close(done) }()
	seen := map[string]bool{}
	var token int64
	pull := func() {
		list, next, err := db.EntriesSince(ctx, user, baby, token)
		if err != nil {
			t.Fatal(err)
		}
		for _, e := range list {
			seen[e.ID] = true
		}
		token = next
	}
	for running := true; running; {
		select {
		case <-done:
			running = false
		default:
			pull()
		}
	}
	pull()
	close(errs)
	for err := range errs {
		t.Fatal(err)
	}
	if len(seen) != writers*each {
		t.Fatalf("the pulls saw %d of %d entries", len(seen), writers*each)
	}
}
