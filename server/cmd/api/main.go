package main

import (
	"context"
	"log"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/ArunNKutty/Baby-Feed-Tracker/server/internal/config"
	"github.com/ArunNKutty/Baby-Feed-Tracker/server/internal/httpapi"
	"github.com/ArunNKutty/Baby-Feed-Tracker/server/internal/store"
)

func main() {
	cfg := config.FromEnv()
	restoring := len(os.Args) > 1 && os.Args[1] == "restore"
	if restoring && len(os.Args) != 3 {
		log.Fatal("usage: ohbaby restore <backup folder>")
	}
	if cfg.JWTSecret == config.DevSecret && !cfg.AllowDevSecret && !restoring {
		log.Fatal("OHBABY_JWT_SECRET is not set. Set a long random secret, or OHBABY_ALLOW_DEV_SECRET=1 on your own machine only.")
	}
	if !cfg.FirebaseConfigured() {
		log.Printf("Firebase sign-in is not configured. Missing %v. Enable Google in Firebase Authentication and set the web app config.", cfg.MissingFirebase())
	}
	var (
		st  *store.Store
		err error
	)
	if strings.HasPrefix(cfg.DBPath, "quack:") {
		if cfg.DuckDBToken == "" || cfg.DuckDBToken == "dev-only-not-for-production" {
			log.Print("DUCKDB_QUACK_TOKEN is missing or the development default. Set a long random token before sharing the DuckDB server.")
		}
		// Railway starts services together and has no Compose depends_on.
		for attempt := 1; attempt <= 30; attempt++ {
			st, err = store.OpenRemote(cfg.DBPath, cfg.DuckDBToken)
			if err == nil {
				break
			}
			log.Printf("DuckDB server not ready (%v). Retry %d/30.", err, attempt)
			time.Sleep(2 * time.Second)
		}
	} else {
		st, err = store.Open(cfg.DBPath)
	}
	if err != nil {
		log.Fatal(err)
	}
	defer st.Close()
	if cfg.BackupKeyID != "" {
		s3 := store.S3{KeyID: cfg.BackupKeyID, Secret: cfg.BackupSecret, Endpoint: cfg.BackupEndpoint, Region: cfg.BackupRegion}
		if err := st.UseS3(context.Background(), s3); err != nil {
			log.Fatalf("backup storage: %v", err)
		}
	}
	if restoring {
		if err := st.Restore(context.Background(), strings.TrimRight(os.Args[2], "/")); err != nil {
			log.Fatal(err)
		}
		log.Print("Restored.")
		return
	}
	if cfg.BackupURL == "" {
		log.Print("OHBABY_BACKUP_URL is not set: no backups are being made.")
	} else {
		go backupDaily(st, cfg.BackupURL)
	}
	srv := &http.Server{
		Addr:    cfg.Addr,
		Handler: httpapi.New(cfg, st).Handler(),
	}
	log.Printf("Oh baby baby! API listening on %s", cfg.Addr)
	if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
		log.Fatal(err)
	}
}

// backupDaily copies the database to url now, then once a day. A folder per
// run keeps old copies; the bucket's own rules say how long.
func backupDaily(st *store.Store, url string) {
	for {
		wait := 24 * time.Hour
		dest := url + "/" + time.Now().UTC().Format("2006-01-02T150405Z")
		ctx, cancel := context.WithTimeout(context.Background(), time.Hour)
		if err := st.Backup(ctx, dest); err != nil {
			log.Printf("backup failed: %v", err)
			wait = time.Hour
		} else {
			log.Printf("backup written to %s", dest)
		}
		cancel()
		time.Sleep(wait)
	}
}
