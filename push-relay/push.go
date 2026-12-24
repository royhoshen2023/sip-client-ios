package main

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net"
	"net/http"
	"regexp"
	"strings"
	"time"
)

const maxBody = 4096

var (
	tokenRe  = regexp.MustCompile(`^[0-9a-fA-F]{64,200}$`)
	callIDRe = regexp.MustCompile(`^[A-Za-z0-9._-]{1,64}$`)
)

// pushRequest is what ModuleSipPhonePush posts. Caller details travel only inside enc, which
// the PBX encrypted for the phone, so the relay can neither read nor forge them.
type pushRequest struct {
	Token       string `json:"token"`
	Environment string `json:"environment"`
	Type        string `json:"type"`
	CallID      string `json:"callId"`
	Enc         string `json:"enc"`
}

// apnsPayload is the push the phone receives.
type apnsPayload struct {
	Aps    struct{} `json:"aps"`
	V      int      `json:"v"`
	Type   string   `json:"type"`
	CallID string   `json:"callId"`
	Enc    string   `json:"enc"`
}

func (p *pushRequest) validate() error {
	switch {
	case !tokenRe.MatchString(p.Token):
		return errors.New("token must be the device's hex push token")
	case p.Environment != "production" && p.Environment != "sandbox":
		return errors.New(`environment must be "production" or "sandbox"`)
	case p.Type != "call" && p.Type != "cancel":
		return errors.New(`type must be "call" or "cancel"`)
	case !callIDRe.MatchString(p.CallID):
		return errors.New("callId must be 1-64 characters of A-Z a-z 0-9 . _ -")
	}
	enc, err := base64.StdEncoding.DecodeString(p.Enc)
	if err != nil || len(enc) < 28 || len(enc) > 1024 { // 12-byte nonce + 16-byte tag at least
		return errors.New("enc must be the base64 AES-GCM box (nonce, ciphertext, tag)")
	}
	return nil
}

type sender interface {
	send(ctx context.Context, environment, deviceToken string, payload []byte) (apnsResult, error)
}

type relay struct {
	apns           sender
	perToken       *limiter
	perClient      *limiter
	clientIPHeader string
	log            *log.Logger
}

func (rl *relay) routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("POST /v1/push", rl.handlePush)
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("content-type", "text/plain")
		io.WriteString(w, "ok\n")
	})
	mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("content-type", "text/plain")
		io.WriteString(w, "SipPhone push relay. PBXs with the ModuleSipPhonePush module post to /v1/push.\n")
	})
	return mux
}

func (rl *relay) handlePush(w http.ResponseWriter, r *http.Request) {
	started := time.Now()
	if !rl.perClient.allow(rl.clientIP(r)) {
		reply(w, http.StatusTooManyRequests, "TooManyRequests")
		return
	}

	var req pushRequest
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBody))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		reply(w, http.StatusBadRequest, "BadRequest: "+jsonError(err))
		return
	}
	if dec.More() {
		reply(w, http.StatusBadRequest, "BadRequest: one JSON object expected")
		return
	}
	if err := req.validate(); err != nil {
		reply(w, http.StatusBadRequest, "BadRequest: "+err.Error())
		return
	}

	token := strings.ToLower(req.Token)
	digest := sha256.Sum256([]byte(token))
	if !rl.perToken.allow(hex.EncodeToString(digest[:])) {
		reply(w, http.StatusTooManyRequests, "TooManyRequests")
		rl.logPush(req, token, http.StatusTooManyRequests, "TooManyRequests (relay limit)", started)
		return
	}

	payload, _ := json.Marshal(apnsPayload{V: 1, Type: req.Type, CallID: req.CallID, Enc: req.Enc})
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
	defer cancel()
	res, err := rl.apns.send(ctx, req.Environment, token, payload)
	if err != nil {
		rl.log.Printf("push env=%s token=%s… type=%s APNs unreachable: %v", req.Environment, token[:8], req.Type, err)
		reply(w, http.StatusBadGateway, "APNsUnreachable")
		return
	}
	reply(w, res.status, res.reason)
	rl.logPush(req, token, res.status, res.reason, started)
}

// clientIP is the PBX's address: Cloudflare's CF-Connecting-IP behind the tunnel, else the peer.
func (rl *relay) clientIP(r *http.Request) string {
	if rl.clientIPHeader != "" {
		if ip := strings.TrimSpace(r.Header.Get(rl.clientIPHeader)); ip != "" {
			return ip
		}
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

// logPush records the outcome without caller details, call id or IP.
func (rl *relay) logPush(req pushRequest, token string, status int, reason string, started time.Time) {
	if reason == "" {
		reason = "-"
	}
	rl.log.Printf("push env=%s token=%s… type=%s status=%d reason=%s ms=%d",
		req.Environment, token[:8], req.Type, status, reason, time.Since(started).Milliseconds())
}

// reply answers like APNs does: the status code, and {"reason": …} unless it succeeded.
func reply(w http.ResponseWriter, status int, reason string) {
	w.Header().Set("content-type", "application/json")
	w.WriteHeader(status)
	if reason == "" {
		io.WriteString(w, "{}")
		return
	}
	json.NewEncoder(w).Encode(map[string]string{"reason": reason})
}

func jsonError(err error) string {
	var tooBig *http.MaxBytesError
	if errors.As(err, &tooBig) {
		return "body over 4 KB"
	}
	return err.Error()
}
