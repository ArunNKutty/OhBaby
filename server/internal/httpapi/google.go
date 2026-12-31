package httpapi

import (
	"net"
	"net/http"
	"time"
)

func (s *Server) refresh(w http.ResponseWriter, r *http.Request) {
	var body struct {
		RefreshToken string `json:"refresh_token"`
	}
	if err := readJSON(r, &body); err != nil || body.RefreshToken == "" {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "refresh_token_required"})
		return
	}
	newRaw := randomHex(32)
	newID := newID()
	expires := time.Now().UTC().Add(30 * 24 * time.Hour)
	userID, err := s.store.RotateRefresh(r.Context(), hashToken(body.RefreshToken), newID, hashToken(newRaw), expires)
	if err != nil {
		writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "invalid_refresh"})
		return
	}
	access, exp, err := s.signAccess(userID)
	if err != nil {
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "token_failed"})
		return
	}
	user, err := s.store.GetUser(r.Context(), userID)
	if err != nil {
		writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "invalid_refresh"})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"access_token":  access,
		"refresh_token": newRaw,
		"expires_in":    int(time.Until(exp).Seconds()),
		"token_type":    "Bearer",
		"user":          map[string]string{"id": user.ID, "email": user.Email},
	})
}

// clientIP is the visitor's address. Railway's edge overwrites X-Real-IP and
// nginx passes it on; RemoteAddr is nginx's, and its port differs every time.
func clientIP(r *http.Request) string {
	if ip := r.Header.Get("X-Real-IP"); ip != "" {
		return ip
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

// allowHit counts a use of key and reports whether it is within limit per hour.
func (s *Server) allowHit(key string, limit int) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := time.Now()
	cut := now.Add(-time.Hour)
	// Addresses not seen for an hour are forgotten, so the map stays small.
	if len(s.hits) > 10000 {
		for k, v := range s.hits {
			if len(v) == 0 || !v[len(v)-1].After(cut) {
				delete(s.hits, k)
			}
		}
	}
	prev := s.hits[key]
	kept := prev[:0]
	for _, t := range prev {
		if t.After(cut) {
			kept = append(kept, t)
		}
	}
	if len(kept) >= limit {
		s.hits[key] = kept
		return false
	}
	s.hits[key] = append(kept, now)
	return true
}

// logout ends the session the refresh token belongs to. It answers the same
// whether or not the token exists.
func (s *Server) logout(w http.ResponseWriter, r *http.Request) {
	var body struct {
		RefreshToken string `json:"refresh_token"`
	}
	if err := readJSON(r, &body); err != nil || body.RefreshToken == "" {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "refresh_token_required"})
		return
	}
	if err := s.store.RevokeRefresh(r.Context(), hashToken(body.RefreshToken)); err != nil {
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "logout_failed"})
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
