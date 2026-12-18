package httpapi

import (
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
)

// The app refuses larger photos.
const maxPhotoBytes = 1_500_000

func (s *Server) getPhoto(w http.ResponseWriter, r *http.Request) {
	userID, _ := s.userID(r)
	babyID := r.PathValue("id")
	if !validUUID(babyID) {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_baby"})
		return
	}
	have, err := parseInt(r.URL.Query().Get("have"))
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_version"})
		return
	}
	photo, version, err := s.store.Photo(r.Context(), userID, babyID, have)
	if err != nil {
		writeStoreError(w, err, "photo_failed")
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, http.StatusOK, map[string]any{"photo": photo, "version": version})
}

// putPhoto takes {"photo": base64}, or null to remove it.
func (s *Server) putPhoto(w http.ResponseWriter, r *http.Request) {
	userID, _ := s.userID(r)
	babyID := r.PathValue("id")
	var body struct {
		Photo *string `json:"photo"`
	}
	// readJSON stops at 1 MiB, too small for a photo.
	if !validUUID(babyID) || json.NewDecoder(io.LimitReader(r.Body, 2<<20+64)).Decode(&body) != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_photo"})
		return
	}
	if body.Photo != nil {
		raw, err := base64.StdEncoding.DecodeString(*body.Photo)
		if err != nil || len(raw) == 0 || len(raw) > maxPhotoBytes {
			writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_photo"})
			return
		}
	}
	version, err := s.store.SetPhoto(r.Context(), userID, babyID, body.Photo)
	if err != nil {
		writeStoreError(w, err, "photo_failed")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"version": version})
}
