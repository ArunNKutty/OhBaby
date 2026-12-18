package store

import (
	"database/sql"
	"path/filepath"
	"testing"

	"github.com/google/uuid"
)

// A database from when version 2 was another migration still gets appointments.
func TestUpgradeFromReusedVersionNumber(t *testing.T) {
	path := filepath.Join(t.TempDir(), "old.duckdb")
	old, err := sql.Open("duckdb", path)
	if err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{
		`CREATE TABLE schema_migrations (version INTEGER PRIMARY KEY, applied_at TIMESTAMPTZ NOT NULL)`,
		`INSERT INTO schema_migrations VALUES (2, now())`,
	} {
		if _, err := old.Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	if err := old.Close(); err != nil {
		t.Fatal(err)
	}
	db, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	user, baby := uuid.NewString(), uuid.NewString()
	if err := db.CreateUser(t.Context(), user, "a@example.com", user); err != nil {
		t.Fatal(err)
	}
	if _, err := db.CreateBaby(t.Context(), user, baby, "Ada", nil); err != nil {
		t.Fatal(err)
	}
	if _, _, err := db.AppointmentsSince(t.Context(), user, baby, 0); err != nil {
		t.Fatal(err)
	}
}
