package httpapi

import (
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestClientIPIgnoresThePort(t *testing.T) {
	r := httptest.NewRequest("POST", "/", nil)
	r.RemoteAddr = "10.0.0.1:1111"
	if got := clientIP(r); got != "10.0.0.1" {
		t.Fatal(got)
	}
	r.Header.Set("X-Real-IP", "203.0.113.7")
	if got := clientIP(r); got != "203.0.113.7" {
		t.Fatal(got)
	}
}

func TestRateLimit(t *testing.T) {
	s := &Server{hits: map[string][]time.Time{}}
	for i := 0; i < 3; i++ {
		if !s.allowHit("a", 3) {
			t.Fatal("refused too early")
		}
	}
	if s.allowHit("a", 3) || !s.allowHit("b", 3) {
		t.Fatal("limit is not per key")
	}
}

func TestEventPropsAreSmall(t *testing.T) {
	out := sanitizeProps(map[string]any{
		"type": strings.Repeat("x", 500), "n": 2.0, "nested": map[string]any{"a": "b"}, "list": []any{"a"}, "notes": "private",
		strings.Repeat("k", 500): 1.0,
	})
	if len(out) != 2 || len(out["type"].(string)) != maxPropLen || out["n"] != 2.0 {
		t.Fatalf("%v", out)
	}
}

func TestLogoutEndsTheSession(t *testing.T) {
	srv, st := newTestServer(t)
	user := "11111111-1111-4111-8111-111111111111"
	if err := st.CreateUser(t.Context(), user, "a@example.invalid", "g1"); err != nil {
		t.Fatal(err)
	}
	tokens, err := srv.issueTokens(t.Context(), user)
	if err != nil {
		t.Fatal(err)
	}
	body := []byte(`{"refresh_token":"` + tokens["refresh_token"].(string) + `"}`)
	if rr := do(srv, "POST", "/v1/auth/logout", "", body); rr.Code != 204 {
		t.Fatalf("logout: %d %s", rr.Code, rr.Body.String())
	}
	if rr := do(srv, "POST", "/v1/auth/refresh", "", body); rr.Code != 401 {
		t.Fatalf("refresh after logout: %d %s", rr.Code, rr.Body.String())
	}
}
