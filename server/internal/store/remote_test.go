package store

import (
	"os"
	"strings"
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
