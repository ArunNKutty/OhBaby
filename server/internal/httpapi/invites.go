package httpapi

import (
	"crypto/rand"
	"encoding/base64"
	"errors"
	"net/http"
	"slices"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/ArunNKutty/Baby-Feed-Tracker/server/internal/store"
)

func (s *Server) family(w http.ResponseWriter, r *http.Request) {
	user, _ := s.userID(r)
	baby := r.PathValue("id")
	if !validUUID(baby) {
		writeJSON(w, 400, map[string]string{"error": "invalid_baby"})
		return
	}
	invites, role, err := s.store.Family(r.Context(), user, baby)
	inviteResponse(w, map[string]any{"invites": invites, "role": role}, err)
}

func (s *Server) createInvite(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Name         string `json:"name"`
		Relationship string `json:"relationship"`
		CanEdit      *bool  `json:"can_edit"`
	}
	baby := r.PathValue("id")
	relationships := []string{"Partner", "Grandparent", "Nanny", "Aunt or uncle", "Family friend", "Other"}
	if readJSON(r, &body) != nil || !validUUID(baby) || body.CanEdit == nil ||
		!slices.Contains(relationships, body.Relationship) || strings.TrimSpace(body.Name) == "" ||
		utf8.RuneCountInString(body.Name) > 80 || strings.IndexFunc(body.Name, unicode.IsControl) >= 0 {
		writeJSON(w, 400, map[string]string{"error": "invalid_invite"})
		return
	}
	user, _ := s.userID(r)
	var code [16]byte
	rand.Read(code[:])
	invite, err := s.store.CreateInvite(r.Context(), user, baby, store.Invite{
		Code: base64.RawURLEncoding.EncodeToString(code[:]), Name: strings.TrimSpace(body.Name),
		Relationship: body.Relationship, CanEdit: *body.CanEdit,
	})
	inviteResponse(w, invite, err)
}

func (s *Server) revokeInvite(w http.ResponseWriter, r *http.Request) {
	user, _ := s.userID(r)
	baby, id := r.PathValue("id"), r.PathValue("inviteId")
	if !validUUID(baby) || !validUUID(id) {
		writeJSON(w, 400, map[string]string{"error": "invalid_id"})
		return
	}
	err := s.store.RevokeInvite(r.Context(), user, baby, id)
	inviteResponse(w, map[string]bool{"removed": true}, err)
}

func (s *Server) acceptInvite(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Code string `json:"code"`
	}
	if readJSON(r, &body) != nil || len(body.Code) != 22 {
		writeJSON(w, 400, map[string]string{"error": "invalid_invite"})
		return
	}
	user, _ := s.userID(r)
	joined, err := s.store.AcceptInvite(r.Context(), user, body.Code)
	inviteResponse(w, joined, err)
}

func inviteResponse(w http.ResponseWriter, result any, err error) {
	w.Header().Set("Cache-Control", "no-store")
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeJSON(w, 404, map[string]string{"error": "not_found"})
	case errors.Is(err, store.ErrConflict):
		writeJSON(w, 409, map[string]string{"error": "already_in_a_family"})
	case err != nil:
		writeJSON(w, 500, map[string]string{"error": "invite_failed"})
	default:
		writeJSON(w, 200, result)
	}
}
