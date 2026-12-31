package store

import (
	"context"
	"database/sql"
	"fmt"
	"os"
	"strings"
)

// restoreSkip is how far Restore moves change numbers past the backup's last.
const restoreSkip = 1_000_000

// S3 is the access to the bucket backups are written to.
type S3 struct{ KeyID, Secret, Endpoint, Region string }

// client runs statements in this process, which is where backup files are read
// and written: the DuckDB server is not allowed to reach files or the network.
func (s *Store) client() database {
	if r, ok := s.db.(remoteDB); ok {
		return localDB{r.local}
	}
	return s.db
}

// UseS3 lets Backup and Restore reach s3:// addresses.
func (s *Store) UseS3(ctx context.Context, c S3) error {
	options := []string{"TYPE s3", "KEY_ID " + quote(c.KeyID), "SECRET " + quote(c.Secret)}
	if c.Region != "" {
		options = append(options, "REGION "+quote(c.Region))
	}
	if c.Endpoint != "" {
		// A host, or an address: MinIO and R2 want the bucket in the path.
		host, insecure := strings.CutPrefix(c.Endpoint, "http://")
		options = append(options, "ENDPOINT "+quote(strings.TrimPrefix(host, "https://")), "URL_STYLE 'path'")
		if insecure {
			options = append(options, "USE_SSL false")
		}
	}
	_, err := s.client().ExecContext(ctx, "CREATE OR REPLACE SECRET backup ("+strings.Join(options, ", ")+")")
	return err
}

func quote(v string) string { return "'" + strings.ReplaceAll(v, "'", "''") + "'" }

// tables are all that the migrations made, except their own record.
func (s *Store) tables(ctx context.Context) ([]string, error) {
	rows, err := s.db.QueryContext(ctx, `SELECT table_name FROM duckdb_tables()
		WHERE database_name = current_database() AND table_name <> 'schema_migrations' ORDER BY table_name`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var name string
		if err := rows.Scan(&name); err != nil {
			return nil, err
		}
		out = append(out, name)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if len(out) == 0 {
		return nil, fmt.Errorf("no tables to back up")
	}
	return out, nil
}

// Backup writes one Parquet file per table into dest, a folder or s3:// address.
//
// shortcut: tables are read one after another, so a save made meanwhile may be
// in one file and not another. Stop the API first if that ever matters.
func (s *Store) Backup(ctx context.Context, dest string) error {
	// After a lost database, an empty copy must not become the newest one.
	var users int
	if err := s.db.QueryRowContext(ctx, `SELECT count(*) FROM users`).Scan(&users); err != nil {
		return err
	}
	if users == 0 {
		return fmt.Errorf("no accounts yet: nothing to back up")
	}
	tables, err := s.tables(ctx)
	if err != nil {
		return err
	}
	if !strings.Contains(dest, "://") {
		if err := os.MkdirAll(dest, 0o700); err != nil {
			return err
		}
	}
	for _, table := range tables {
		from := "SELECT * FROM " + table
		if r, ok := s.db.(remoteDB); ok {
			from = "FROM quack_query(" + quote(r.uri) + ", " + quote(from) + ", token := " + quote(r.token) + ", disable_ssl := true)"
		}
		if _, err := s.client().ExecContext(ctx, "COPY ("+from+") TO "+quote(dest+"/"+table+".parquet")+" (FORMAT parquet)"); err != nil {
			return fmt.Errorf("back up %s: %w", table, err)
		}
	}
	return nil
}

// Restore loads a Backup into a database that has no accounts yet. After a
// failure it can be run again.
func (s *Store) Restore(ctx context.Context, src string) (err error) {
	var users int
	if err := s.db.QueryRowContext(ctx, `SELECT count(*) FROM users`).Scan(&users); err != nil {
		return err
	}
	if users > 0 {
		return fmt.Errorf("this database already has %d accounts: restore into an empty one", users)
	}
	tables, err := s.tables(ctx)
	if err != nil {
		return err
	}
	defer func() {
		// Accounts are what make Restore refuse to run, so a failed one leaves none.
		if err != nil {
			_ = s.exec(ctx, "DELETE FROM users")
		}
	}()
	for _, table := range tables {
		// An earlier try may have left rows behind.
		if err := s.exec(ctx, "DELETE FROM "+table); err != nil {
			return fmt.Errorf("restore %s: %w", table, err)
		}
		if err := s.restoreTable(ctx, table, src+"/"+table+".parquet"); err != nil {
			return fmt.Errorf("restore %s: %w", table, err)
		}
	}
	// New changes must get higher numbers than any a phone has seen, or it would
	// never pull them. Phones saw changes made after the backup, so go well past.
	//
	// shortcut: covers a million changes since the backup; raise it if a day
	// ever holds more.
	var last int64
	if err := s.db.QueryRowContext(ctx, `SELECT greatest(
		(SELECT coalesce(max(change_no), 0) FROM entries),
		(SELECT coalesce(max(change_no), 0) FROM appointments),
		(SELECT coalesce(max(greatest(last_change, photo_version)), 0) FROM babies))`).Scan(&last); err != nil {
		return err
	}
	_, err = s.db.ExecContext(ctx, `SELECT max(nextval('change_seq')) FROM range(?)`, last+restoreSkip)
	return err
}

// restoreTable reads a file here and sends its rows as text, which the database
// turns back into each column's type. It works for a file and a Quack database.
func (s *Store) restoreTable(ctx context.Context, table, file string) error {
	rows, err := s.client().QueryContext(ctx, "SELECT COLUMNS(*)::VARCHAR FROM read_parquet("+quote(file)+")")
	if err != nil {
		return err
	}
	defer rows.Close()
	cols, err := rows.Columns()
	if err != nil {
		return err
	}
	row := "(" + strings.TrimSuffix(strings.Repeat("?, ", len(cols)), ", ") + ")"
	var values []string
	var args []any
	send := func() error {
		if len(values) == 0 {
			return nil
		}
		err := s.exec(ctx, "INSERT INTO "+table+" ("+strings.Join(cols, ", ")+") VALUES "+strings.Join(values, ", "), args...)
		values, args = values[:0], args[:0]
		return err
	}
	for rows.Next() {
		got := make([]sql.NullString, len(cols))
		into := make([]any, len(cols))
		for i := range got {
			into[i] = &got[i]
		}
		if err := rows.Scan(into...); err != nil {
			return err
		}
		for _, v := range got {
			if v.Valid {
				args = append(args, v.String)
			} else {
				args = append(args, nil)
			}
		}
		values = append(values, row)
		if len(values) == 200 {
			if err := send(); err != nil {
				return err
			}
		}
	}
	if err := rows.Err(); err != nil {
		return err
	}
	return send()
}
