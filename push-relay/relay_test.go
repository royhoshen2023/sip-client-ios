package main

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"io"
	"log"
	"math/big"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

const (
	testToken = "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90"
	testTopic = "com.royhoshen2023.sipphone.voip"
)

var testEnc = base64.StdEncoding.EncodeToString(make([]byte, 60))

type apnsCall struct {
	path    string
	headers http.Header
	body    []byte
}

// fakeAPNs records requests and answers with the queued status/reason pairs (then 200).
type fakeAPNs struct {
	mu      sync.Mutex
	calls   []apnsCall
	answers []struct {
		status int
		reason string
	}
}

func (f *fakeAPNs) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	body, _ := io.ReadAll(r.Body)
	f.mu.Lock()
	f.calls = append(f.calls, apnsCall{r.URL.Path, r.Header.Clone(), body})
	status, reason := 200, ""
	if len(f.answers) > 0 {
		status, reason = f.answers[0].status, f.answers[0].reason
		f.answers = f.answers[1:]
	}
	f.mu.Unlock()
	w.WriteHeader(status)
	if reason != "" {
		json.NewEncoder(w).Encode(map[string]string{"reason": reason})
	}
}

func (f *fakeAPNs) answer(status int, reason string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.answers = append(f.answers, struct {
		status int
		reason string
	}{status, reason})
}

type harness struct {
	t       *testing.T
	key     *ecdsa.PrivateKey
	signer  *tokenSigner
	prod    *fakeAPNs
	sandbox *fakeAPNs
	relay   *relay
	server  *httptest.Server
}

func newHarness(t *testing.T) *harness {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	h := &harness{t: t, key: key, prod: &fakeAPNs{}, sandbox: &fakeAPNs{}}
	prod := httptest.NewServer(h.prod)
	sandbox := httptest.NewServer(h.sandbox)
	t.Cleanup(prod.Close)
	t.Cleanup(sandbox.Close)

	h.signer = newTokenSigner("ABCDE12345", "KEY1234567", key)
	h.relay = &relay{
		apns:           newAPNSClient(h.signer, testTopic, prod.URL, sandbox.URL, prod.Client()),
		perToken:       newLimiter(10, 20),
		perClient:      newLimiter(100, 300),
		clientIPHeader: "CF-Connecting-IP",
		log:            log.New(io.Discard, "", 0),
	}
	h.server = httptest.NewServer(h.relay.routes())
	t.Cleanup(h.server.Close)
	return h
}

func (h *harness) post(body string, headers ...string) (int, string) {
	h.t.Helper()
	req, _ := http.NewRequest(http.MethodPost, h.server.URL+"/v1/push", strings.NewReader(body))
	for i := 0; i+1 < len(headers); i += 2 {
		req.Header.Set(headers[i], headers[i+1])
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		h.t.Fatal(err)
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(resp.Body)
	var parsed struct {
		Reason string `json:"reason"`
	}
	if err := json.Unmarshal(data, &parsed); err != nil {
		h.t.Fatalf("reply is not JSON: %q", data)
	}
	return resp.StatusCode, parsed.Reason
}

func request(fields map[string]any) string {
	r := map[string]any{"token": testToken, "environment": "production", "type": "call", "callId": "1703412345.123", "enc": testEnc}
	for k, v := range fields {
		if v == nil {
			delete(r, k)
		} else {
			r[k] = v
		}
	}
	b, _ := json.Marshal(r)
	return string(b)
}

func TestPushIsForwardedToAPNs(t *testing.T) {
	h := newHarness(t)
	status, reason := h.post(request(map[string]any{"token": strings.ToUpper(testToken)}))
	if status != 200 || reason != "" {
		t.Fatalf("got %d %q, want 200", status, reason)
	}
	if len(h.prod.calls) != 1 || len(h.sandbox.calls) != 0 {
		t.Fatalf("production calls %d, sandbox calls %d", len(h.prod.calls), len(h.sandbox.calls))
	}
	call := h.prod.calls[0]
	if call.path != "/3/device/"+testToken {
		t.Errorf("path %q (token should be lowercased)", call.path)
	}
	want := map[string]string{
		"apns-topic": testTopic, "apns-push-type": "voip", "apns-priority": "10",
		"apns-expiration": "0", "content-type": "application/json",
	}
	for name, value := range want {
		if got := call.headers.Get(name); got != value {
			t.Errorf("header %s = %q, want %q", name, got, value)
		}
	}
	var payload map[string]any
	if err := json.Unmarshal(call.body, &payload); err != nil {
		t.Fatal(err)
	}
	if len(payload) != 5 || payload["v"] != 1.0 || payload["type"] != "call" ||
		payload["callId"] != "1703412345.123" || payload["enc"] != testEnc {
		t.Errorf("payload %s", call.body)
	}
	if aps, ok := payload["aps"].(map[string]any); !ok || len(aps) != 0 {
		t.Errorf("aps should be an empty object: %s", call.body)
	}
	verifyJWT(t, strings.TrimPrefix(call.headers.Get("authorization"), "bearer "), &h.key.PublicKey)
}

func verifyJWT(t *testing.T, jwt string, pub *ecdsa.PublicKey) {
	t.Helper()
	parts := strings.Split(jwt, ".")
	if len(parts) != 3 {
		t.Fatalf("jwt %q", jwt)
	}
	header, _ := base64.RawURLEncoding.DecodeString(parts[0])
	claims, _ := base64.RawURLEncoding.DecodeString(parts[1])
	var hd map[string]string
	var cl map[string]any
	json.Unmarshal(header, &hd)
	json.Unmarshal(claims, &cl)
	if hd["alg"] != "ES256" || hd["kid"] != "KEY1234567" || cl["iss"] != "ABCDE12345" {
		t.Errorf("jwt header %s claims %s", header, claims)
	}
	if iat, _ := cl["iat"].(float64); time.Since(time.Unix(int64(iat), 0)).Abs() > time.Minute {
		t.Errorf("iat %v", cl["iat"])
	}
	sig, _ := base64.RawURLEncoding.DecodeString(parts[2])
	digest := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if len(sig) != 64 || !ecdsa.Verify(pub, digest[:], new(big.Int).SetBytes(sig[:32]), new(big.Int).SetBytes(sig[32:])) {
		t.Error("jwt signature does not verify")
	}
}

func TestSandboxGoesToSandbox(t *testing.T) {
	h := newHarness(t)
	if status, _ := h.post(request(map[string]any{"environment": "sandbox", "type": "cancel"})); status != 200 {
		t.Fatalf("status %d", status)
	}
	if len(h.sandbox.calls) != 1 || len(h.prod.calls) != 0 {
		t.Fatalf("production calls %d, sandbox calls %d", len(h.prod.calls), len(h.sandbox.calls))
	}
}

func TestInvalidRequestsAreRefused(t *testing.T) {
	h := newHarness(t)
	cases := map[string]string{
		"short token":       request(map[string]any{"token": "abcd"}),
		"non-hex token":     request(map[string]any{"token": strings.Repeat("z", 64)}),
		"no token":          request(map[string]any{"token": nil}),
		"bad environment":   request(map[string]any{"environment": "dev"}),
		"bad type":          request(map[string]any{"type": "message"}),
		"empty callId":      request(map[string]any{"callId": ""}),
		"callId characters": request(map[string]any{"callId": "a b"}),
		"enc not base64":    request(map[string]any{"enc": "***"}),
		"enc too short":     request(map[string]any{"enc": base64.StdEncoding.EncodeToString(make([]byte, 20))}),
		"enc too long":      request(map[string]any{"enc": base64.StdEncoding.EncodeToString(make([]byte, 1100))}),
		"plain caller":      request(map[string]any{"caller": "203"}),
		"plain name":        request(map[string]any{"callerName": "Reception"}),
		"topic":             request(map[string]any{"topic": "com.other.app.voip"}),
		"two objects":       request(nil) + request(nil),
		"not JSON":          "token=abc",
		"too big":           request(map[string]any{"pad": strings.Repeat("x", 5000)}),
	}
	for name, body := range cases {
		if status, reason := h.post(body); status != 400 || !strings.HasPrefix(reason, "BadRequest") {
			t.Errorf("%s: got %d %q, want 400 BadRequest", name, status, reason)
		}
	}
	if len(h.prod.calls) != 0 {
		t.Errorf("%d invalid requests reached APNs", len(h.prod.calls))
	}

	resp, _ := http.Get(h.server.URL + "/v1/push")
	if resp.StatusCode != http.StatusMethodNotAllowed {
		t.Errorf("GET /v1/push: %d", resp.StatusCode)
	}
}

func TestAPNsAnswerIsPassedThrough(t *testing.T) {
	h := newHarness(t)
	h.prod.answer(410, "Unregistered")
	h.prod.answer(400, "BadDeviceToken")
	if status, reason := h.post(request(nil)); status != 410 || reason != "Unregistered" {
		t.Errorf("got %d %q, want 410 Unregistered", status, reason)
	}
	if status, reason := h.post(request(nil)); status != 400 || reason != "BadDeviceToken" {
		t.Errorf("got %d %q, want 400 BadDeviceToken", status, reason)
	}
}

func TestExpiredProviderTokenIsReplaced(t *testing.T) {
	h := newHarness(t)
	h.prod.answer(403, "ExpiredProviderToken")
	if status, reason := h.post(request(nil)); status != 403 || reason != "ExpiredProviderToken" {
		t.Fatalf("got %d %q", status, reason)
	}
	h.post(request(nil))
	first := h.prod.calls[0].headers.Get("authorization")
	second := h.prod.calls[1].headers.Get("authorization")
	if first == second {
		t.Error("the refused provider token was used again")
	}

	// Otherwise the token is reused until it is 40 minutes old.
	h.post(request(nil))
	if third := h.prod.calls[2].headers.Get("authorization"); third != second {
		t.Error("provider token not reused")
	}
	h.signer.now = func() time.Time { return time.Now().Add(41 * time.Minute) }
	h.post(request(nil))
	if fourth := h.prod.calls[3].headers.Get("authorization"); fourth == second {
		t.Error("provider token not renewed after 40 minutes")
	}
}

func TestUnreachableAPNs(t *testing.T) {
	h := newHarness(t)
	h.relay.apns = newAPNSClient(h.signer, testTopic, "http://127.0.0.1:1", "http://127.0.0.1:1", nil)
	if status, reason := h.post(request(nil)); status != 502 || reason != "APNsUnreachable" {
		t.Errorf("got %d %q", status, reason)
	}
}

func TestPerTokenLimit(t *testing.T) {
	h := newHarness(t)
	h.relay.perToken = newLimiter(2, 1)
	for i := 0; i < 2; i++ {
		if status, _ := h.post(request(nil)); status != 200 {
			t.Fatalf("push %d: %d", i+1, status)
		}
	}
	if status, reason := h.post(request(nil)); status != 429 || reason != "TooManyRequests" {
		t.Errorf("third push: %d %q, want 429", status, reason)
	}
	other := strings.Repeat("b", 64)
	if status, _ := h.post(request(map[string]any{"token": other})); status != 200 {
		t.Errorf("another token was limited too: %d", status)
	}
	if len(h.prod.calls) != 3 {
		t.Errorf("%d pushes reached APNs, want 3", len(h.prod.calls))
	}
}

func TestPerClientLimitUsesCloudflareHeader(t *testing.T) {
	h := newHarness(t)
	h.relay.perClient = newLimiter(1, 1)
	if status, _ := h.post(request(nil), "CF-Connecting-IP", "198.51.100.7"); status != 200 {
		t.Fatalf("first: %d", status)
	}
	if status, _ := h.post(request(nil), "CF-Connecting-IP", "198.51.100.7"); status != 429 {
		t.Errorf("second from the same PBX: %d, want 429", status)
	}
	if status, _ := h.post(request(nil), "CF-Connecting-IP", "203.0.113.9"); status != 200 {
		t.Errorf("another PBX: %d, want 200", status)
	}
}

func TestLimiterRefillsAndSweeps(t *testing.T) {
	now := time.Unix(1_700_000_000, 0)
	l := newLimiter(2, 60) // one a second
	l.now = func() time.Time { return now }
	if !l.allow("k") || !l.allow("k") || l.allow("k") {
		t.Fatal("burst of 2 not enforced")
	}
	now = now.Add(1500 * time.Millisecond)
	if !l.allow("k") || l.allow("k") {
		t.Error("refill of one token a second not applied")
	}
	l.allow("other")
	now = now.Add(time.Minute)
	l.sweep()
	if l.size() != 0 {
		t.Errorf("%d buckets left after they refilled", l.size())
	}
	if !newLimiter(1, 0).allow("x") || !newLimiter(1, 0).allow("x") {
		t.Error("a rate of 0 should disable the limit")
	}
}

func TestHealthz(t *testing.T) {
	h := newHarness(t)
	resp, err := http.Get(h.server.URL + "/healthz")
	if err != nil || resp.StatusCode != 200 {
		t.Fatalf("healthz: %v %v", err, resp)
	}
}

func TestParseKeyAcceptsP8WithAndWithoutHeaders(t *testing.T) {
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	der, _ := x509.MarshalPKCS8PrivateKey(key)
	withHeaders := pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der})
	path := filepath.Join(t.TempDir(), "AuthKey.p8")
	os.WriteFile(path, withHeaders, 0o600)
	if _, err := loadKey("", path); err != nil {
		t.Errorf("file with headers: %v", err)
	}
	lines := strings.Split(strings.TrimSpace(string(withHeaders)), "\n")
	body := strings.Join(lines[1:len(lines)-1], "\n")
	if _, err := parseKey([]byte(body)); err != nil {
		t.Errorf("without headers: %v", err)
	}

	// APNS_KEY in .env: one line, as the joined base64, as PEM with literal \n, or PEM with spaces.
	oneLine := strings.Join(lines[1:len(lines)-1], "")
	for name, value := range map[string]string{
		"joined base64":   oneLine,
		"PEM with \\n":    strings.Join(lines, `\n`),
		"PEM on one line": strings.Join(lines, " "),
		"multi-line PEM":  string(withHeaders),
	} {
		got, err := loadKey(value, filepath.Join(t.TempDir(), "missing.p8"))
		if err != nil || !got.Equal(key) {
			t.Errorf("APNS_KEY as %s: %v", name, err)
		}
	}
	other, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	otherDer, _ := x509.MarshalPKCS8PrivateKey(other)
	otherPath := filepath.Join(t.TempDir(), "other.p8")
	os.WriteFile(otherPath, pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: otherDer}), 0o600)
	if got, _ := loadKey(oneLine, otherPath); !got.Equal(key) {
		t.Error("APNS_KEY should win over the key file")
	}
	if _, err := loadKey("", filepath.Join(t.TempDir(), "missing.p8")); err == nil || !strings.Contains(err.Error(), "set APNS_KEY") {
		t.Errorf("missing key error: %v", err)
	}
	if _, err := parseKey([]byte("hello")); err == nil {
		t.Error("garbage accepted")
	}
	p384, _ := ecdsa.GenerateKey(elliptic.P384(), rand.Reader)
	der384, _ := x509.MarshalPKCS8PrivateKey(p384)
	if _, err := parseKey(pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der384})); err == nil {
		t.Error("P-384 key accepted")
	}
}

func TestConfigNeedsKeyIDs(t *testing.T) {
	t.Setenv("APNS_TEAM_ID", "")
	t.Setenv("APNS_KEY_ID", "")
	if _, err := loadConfig(); err == nil || !strings.Contains(err.Error(), ".env") {
		t.Errorf("missing key ID: %v", err)
	}
	t.Setenv("APNS_KEY_ID", "KEY1234567")
	if c, err := loadConfig(); err != nil || c.teamID != "XPW47L5J64" {
		t.Errorf("team ID should default to SipPhone's: %+v, %v", c, err)
	}
	t.Setenv("APNS_TEAM_ID", "abcde12345")
	t.Setenv("APNS_KEY_ID", "KEY1234567")
	t.Setenv("TOKEN_PER_MINUTE", "5")
	c, err := loadConfig()
	if err != nil || c.teamID != "ABCDE12345" || c.tokenPerMinute != 5 || c.topic != testTopic {
		t.Errorf("config %+v, %v", c, err)
	}
	t.Setenv("TOKEN_PER_MINUTE", "lots")
	if _, err := loadConfig(); err == nil {
		t.Error("non-numeric limit accepted")
	}
}
