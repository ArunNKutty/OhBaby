package httpapi

import (
	"net/http"
	"slices"
	"testing"
)

func TestInterestNeedsAnAccount(t *testing.T) {
	srv, st := newTestServer(t)
	if rr := do(srv, http.MethodPost, "/v1/interest", "", []byte(`{"email":"x@example.com"}`)); rr.Code != http.StatusUnauthorized {
		t.Fatalf("without an account: %d", rr.Code)
	}
	user := "11111111-1111-4111-8111-111111111111"
	token := newFamily(t, srv, st, user, "33333333-3333-4333-8333-333333333333")
	for range 2 { // Asking twice is fine.
		if rr := do(srv, http.MethodPost, "/v1/interest", token, nil); rr.Code != http.StatusNoContent {
			t.Fatalf("interest: %d %s", rr.Code, rr.Body.String())
		}
	}
	if got, err := st.InterestedEmails(t.Context()); err != nil || !slices.Equal(got, []string{user + "@example.com"}) {
		t.Fatalf("interested: %v %v", got, err)
	}
	if rr := do(srv, http.MethodDelete, "/v1/me", token, nil); rr.Code != http.StatusNoContent {
		t.Fatalf("delete account: %d", rr.Code)
	}
	if got, err := st.InterestedEmails(t.Context()); err != nil || len(got) != 0 {
		t.Fatalf("after deleting the account: %v %v", got, err)
	}
}
