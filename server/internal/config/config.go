package config

import (
	"os"
	"strings"
)

// DevSecret signs sessions on a developer's machine. It is public, so the
// server starts with it only when told to.
const DevSecret = "dev-only-not-for-production"

// Config is process configuration. Secrets come only from the environment.
type Config struct {
	Addr                  string
	DBPath                string
	DuckDBToken           string
	JWTSecret             string
	AllowedOrigins        []string
	AppOrigins            []string
	FirebaseAPIKey        string
	FirebaseAuthDomain    string
	FirebaseProjectID     string
	FirebaseAppID         string
	FirebaseSenderID      string
	FirebaseStorageBucket string
	FirebaseKeysURL       string
	WebRoot               string
	// BackupURL is where the nightly copy goes: s3://bucket/folder. Empty: none.
	BackupURL      string
	BackupKeyID    string
	BackupSecret   string
	BackupEndpoint string
	BackupRegion   string
	// AllowDevSecret is for a machine of one's own only.
	AllowDevSecret bool
}

func FromEnv() Config {
	return Config{
		Addr:                  env("OHBABY_ADDR", ":47220"),
		DBPath:                env("OHBABY_DB", "data/ohbaby.duckdb"),
		DuckDBToken:           os.Getenv("DUCKDB_QUACK_TOKEN"),
		JWTSecret:             env("OHBABY_JWT_SECRET", DevSecret),
		AllowedOrigins:        split(env("OHBABY_ALLOWED_ORIGINS", "http://127.0.0.1:47219,http://localhost:47219,http://127.0.0.1:47221,http://localhost:47221")),
		AppOrigins:            split(env("OHBABY_APP_ORIGINS", "http://127.0.0.1:47219,http://localhost:47219,http://127.0.0.1:47221,http://localhost:47221")),
		FirebaseAPIKey:        os.Getenv("FIREBASE_API_KEY"),
		FirebaseAuthDomain:    os.Getenv("FIREBASE_AUTH_DOMAIN"),
		FirebaseProjectID:     os.Getenv("FIREBASE_PROJECT_ID"),
		FirebaseAppID:         os.Getenv("FIREBASE_APP_ID"),
		FirebaseSenderID:      os.Getenv("FIREBASE_MESSAGING_SENDER_ID"),
		FirebaseStorageBucket: os.Getenv("FIREBASE_STORAGE_BUCKET"),
		FirebaseKeysURL:       env("FIREBASE_JWKS_URL", "https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com"),
		WebRoot:               os.Getenv("OHBABY_WEB_ROOT"),
		BackupURL:             strings.TrimRight(os.Getenv("OHBABY_BACKUP_URL"), "/"),
		BackupKeyID:           os.Getenv("OHBABY_BACKUP_S3_KEY_ID"),
		BackupSecret:          os.Getenv("OHBABY_BACKUP_S3_SECRET"),
		BackupEndpoint:        os.Getenv("OHBABY_BACKUP_S3_ENDPOINT"),
		BackupRegion:          os.Getenv("OHBABY_BACKUP_S3_REGION"),
		AllowDevSecret:        os.Getenv("OHBABY_ALLOW_DEV_SECRET") == "1",
	}
}

func (c Config) FirebaseConfigured() bool {
	return len(c.MissingFirebase()) == 0
}

func (c Config) MissingFirebase() []string {
	need := []struct{ key, val string }{
		{"FIREBASE_API_KEY", c.FirebaseAPIKey},
		{"FIREBASE_AUTH_DOMAIN", c.FirebaseAuthDomain},
		{"FIREBASE_PROJECT_ID", c.FirebaseProjectID},
		{"FIREBASE_APP_ID", c.FirebaseAppID},
		{"FIREBASE_MESSAGING_SENDER_ID", c.FirebaseSenderID},
	}
	var missing []string
	for _, item := range need {
		if strings.TrimSpace(item.val) == "" {
			missing = append(missing, item.key)
		}
	}
	return missing
}

func env(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}

func split(v string) []string {
	parts := strings.Split(v, ",")
	out := make([]string, 0, len(parts))
	for _, p := range parts {
		p = strings.TrimSpace(p)
		if p != "" {
			out = append(out, p)
		}
	}
	return out
}
