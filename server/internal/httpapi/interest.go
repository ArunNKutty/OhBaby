package httpapi

import "net/http"

// postInterest puts the signed-in account on the bedside button's list. Every
// account's email is verified: firebaseExchange refuses the others.
func (s *Server) postInterest(w http.ResponseWriter, r *http.Request) {
	id, _ := s.userID(r)
	if err := s.store.SaveInterest(r.Context(), id); err != nil {
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "save_failed"})
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
