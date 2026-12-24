package main

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"regexp"
	"strings"
	"sync"
	"time"
)

// Apple accepts a provider token for up to an hour and refuses new ones more often than every
// 20 minutes, so one token is reused for 40 minutes.
const jwtMaxAge = 40 * time.Minute

var pemMarker = regexp.MustCompile(`-----[A-Z ]+-----`)

// loadKey returns the APNs .p8 auth key from the APNS_KEY value if there is one, else from the file.
func loadKey(value, path string) (*ecdsa.PrivateKey, error) {
	if strings.TrimSpace(value) != "" {
		key, err := parseKey([]byte(strings.ReplaceAll(value, `\n`, "\n")))
		if err != nil {
			return nil, fmt.Errorf("APNS_KEY: %w", err)
		}
		return key, nil
	}
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil, errors.New("no APNs key: set APNS_KEY to the .p8 file's contents (in .env or in the compose file), " +
			"or mount the file at " + path)
	}
	if err != nil {
		return nil, fmt.Errorf("APNs key file %s: %w", path, err)
	}
	key, err := parseKey(data)
	if err != nil {
		return nil, fmt.Errorf("APNs key file %s: %w", path, err)
	}
	return key, nil
}

// parseKey reads a .p8 key (PKCS#8, P-256): a PEM file, or just its base64 lines, joined or not.
func parseKey(data []byte) (*ecdsa.PrivateKey, error) {
	var der []byte
	if block, _ := pem.Decode(data); block != nil {
		der = block.Bytes
	} else {
		raw := strings.Join(strings.Fields(pemMarker.ReplaceAllString(string(data), "")), "")
		decoded, err := base64.StdEncoding.DecodeString(raw)
		if err != nil {
			return nil, errors.New("not a .p8 key (no PEM block, not base64)")
		}
		der = decoded
	}
	parsed, err := x509.ParsePKCS8PrivateKey(der)
	if err != nil {
		return nil, fmt.Errorf("not a .p8 key: %w", err)
	}
	key, ok := parsed.(*ecdsa.PrivateKey)
	if !ok || key.Curve != elliptic.P256() {
		return nil, errors.New("not an APNs key (expected an ECDSA P-256 key)")
	}
	return key, nil
}

// tokenSigner makes and caches the ES256 provider token (JWT) APNs wants in every request.
type tokenSigner struct {
	teamID, keyID string
	key           *ecdsa.PrivateKey
	now           func() time.Time

	mu     sync.Mutex
	jwt    string
	issued time.Time
}

func newTokenSigner(teamID, keyID string, key *ecdsa.PrivateKey) *tokenSigner {
	return &tokenSigner{teamID: teamID, keyID: keyID, key: key, now: time.Now}
}

func (s *tokenSigner) token() (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.now()
	if s.jwt != "" && now.Sub(s.issued) < jwtMaxAge {
		return s.jwt, nil
	}
	header, _ := json.Marshal(map[string]string{"alg": "ES256", "kid": s.keyID})
	claims, _ := json.Marshal(map[string]any{"iss": s.teamID, "iat": now.Unix()})
	input := b64url(header) + "." + b64url(claims)
	digest := sha256.Sum256([]byte(input))
	r, sig, err := ecdsa.Sign(rand.Reader, s.key, digest[:])
	if err != nil {
		return "", err
	}
	raw := make([]byte, 64) // JWT ES256 signatures are raw r||s, 32 bytes each
	r.FillBytes(raw[:32])
	sig.FillBytes(raw[32:])
	s.jwt = input + "." + b64url(raw)
	s.issued = now
	return s.jwt, nil
}

// invalidate drops the cached token if it is still the one APNs refused.
func (s *tokenSigner) invalidate(jwt string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.jwt == jwt {
		s.jwt = ""
	}
}

func b64url(b []byte) string { return base64.RawURLEncoding.EncodeToString(b) }

// apnsClient sends VoIP pushes for one app (topic) over a reused HTTP/2 connection.
type apnsClient struct {
	signer *tokenSigner
	topic  string
	hosts  map[string]string // environment -> base URL
	http   *http.Client
}

type apnsResult struct {
	status int
	reason string
}

func newAPNSClient(signer *tokenSigner, topic, productionURL, sandboxURL string, client *http.Client) *apnsClient {
	if client == nil {
		transport := http.DefaultTransport.(*http.Transport).Clone()
		transport.ForceAttemptHTTP2 = true
		transport.IdleConnTimeout = 10 * time.Minute
		client = &http.Client{Timeout: 8 * time.Second, Transport: transport}
	}
	return &apnsClient{
		signer: signer,
		topic:  topic,
		hosts:  map[string]string{"production": productionURL, "sandbox": sandboxURL},
		http:   client,
	}
}

func (c *apnsClient) send(ctx context.Context, environment, deviceToken string, payload []byte) (apnsResult, error) {
	base, ok := c.hosts[environment]
	if !ok {
		return apnsResult{}, fmt.Errorf("unknown environment %q", environment)
	}
	res, err := c.post(ctx, base, deviceToken, payload)
	if err != nil && ctx.Err() == nil {
		// A pooled connection Apple has closed fails once; try again on a new one.
		res, err = c.post(ctx, base, deviceToken, payload)
	}
	return res, err
}

func (c *apnsClient) post(ctx context.Context, base, deviceToken string, payload []byte) (apnsResult, error) {
	jwt, err := c.signer.token()
	if err != nil {
		return apnsResult{}, fmt.Errorf("signing the provider token: %w", err)
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, base+"/3/device/"+deviceToken, bytes.NewReader(payload))
	if err != nil {
		return apnsResult{}, err
	}
	req.Header.Set("authorization", "bearer "+jwt)
	req.Header.Set("apns-topic", c.topic)
	req.Header.Set("apns-push-type", "voip")
	req.Header.Set("apns-priority", "10")
	req.Header.Set("apns-expiration", "0")
	req.Header.Set("content-type", "application/json")

	resp, err := c.http.Do(req)
	if err != nil {
		return apnsResult{}, err
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
	var parsed struct {
		Reason string `json:"reason"`
	}
	_ = json.Unmarshal(body, &parsed)
	if parsed.Reason == "ExpiredProviderToken" {
		c.signer.invalidate(jwt)
	}
	return apnsResult{status: resp.StatusCode, reason: parsed.Reason}, nil
}
