// SipPhone push relay: holds the app's APNs auth key and forwards VoIP pushes from MikoPBX
// servers running ModuleSipPhonePush, so PBX owners never need the key. See README.md.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"
)

type config struct {
	teamID, keyID, keyFile, topic string
	key                           string // APNS_KEY: the .p8 contents, used instead of keyFile
	listen, clientIPHeader        string
	productionURL, sandboxURL     string
	tokenBurst, clientBurst       int
	tokenPerMinute, clientPerMin  float64
}

func env(name, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(name)); v != "" {
		return v
	}
	return fallback
}

func envNumber(name string, fallback float64) (float64, error) {
	v := env(name, "")
	if v == "" {
		return fallback, nil
	}
	n, err := strconv.ParseFloat(v, 64)
	if err != nil || n < 0 {
		return 0, fmt.Errorf("%s must be a number >= 0", name)
	}
	return n, nil
}

func loadConfig() (config, error) {
	c := config{
		teamID:         strings.ToUpper(env("APNS_TEAM_ID", "XPW47L5J64")),
		keyID:          strings.ToUpper(env("APNS_KEY_ID", "")),
		key:            env("APNS_KEY", ""),
		keyFile:        env("APNS_KEY_FILE", "/run/secrets/apns_key"),
		topic:          env("APNS_TOPIC", "com.royhoshen2023.sipphone.voip"),
		listen:         env("LISTEN", ":8080"),
		clientIPHeader: env("CLIENT_IP_HEADER", ""),
		productionURL:  strings.TrimRight(env("APNS_PRODUCTION_URL", "https://api.push.apple.com"), "/"),
		sandboxURL:     strings.TrimRight(env("APNS_SANDBOX_URL", "https://api.sandbox.push.apple.com"), "/"),
	}
	if c.keyID == "" {
		return c, errors.New("APNS_KEY_ID is not set: put the key's 10-character ID in .env next to the compose file, " +
			"or in the compose file's environment section")
	}
	if len(c.teamID) != 10 || len(c.keyID) != 10 {
		return c, errors.New("APNS_TEAM_ID and APNS_KEY_ID must be 10 characters each")
	}
	if !strings.HasSuffix(c.topic, ".voip") {
		return c, errors.New("APNS_TOPIC must be the app's bundle ID followed by .voip")
	}
	limits := []struct {
		name     string
		fallback float64
		target   *float64
	}{
		{"TOKEN_PER_MINUTE", 20, &c.tokenPerMinute},
		{"CLIENT_PER_MINUTE", 300, &c.clientPerMin},
	}
	for _, l := range limits {
		n, err := envNumber(l.name, l.fallback)
		if err != nil {
			return c, err
		}
		*l.target = n
	}
	tokenBurst, err := envNumber("TOKEN_BURST", 10)
	if err != nil {
		return c, err
	}
	clientBurst, err := envNumber("CLIENT_BURST", 100)
	if err != nil {
		return c, err
	}
	c.tokenBurst, c.clientBurst = int(tokenBurst), int(clientBurst)
	return c, nil
}

func main() {
	healthcheck := flag.Bool("healthcheck", false, "check that the relay on LISTEN answers, for Docker's HEALTHCHECK")
	flag.Parse()
	logger := log.New(os.Stdout, "", log.LstdFlags|log.LUTC)

	if *healthcheck {
		os.Exit(runHealthcheck(env("LISTEN", ":8080")))
	}

	cfg, err := loadConfig()
	if err != nil {
		logger.Fatal(err)
	}
	key, err := loadKey(cfg.key, cfg.keyFile)
	if err != nil {
		logger.Fatal(err)
	}

	rl := &relay{
		apns: newAPNSClient(newTokenSigner(cfg.teamID, cfg.keyID, key), cfg.topic,
			cfg.productionURL, cfg.sandboxURL, nil),
		perToken:       newLimiter(cfg.tokenBurst, cfg.tokenPerMinute),
		perClient:      newLimiter(cfg.clientBurst, cfg.clientPerMin),
		clientIPHeader: cfg.clientIPHeader,
		log:            logger,
	}
	go func() {
		for range time.Tick(time.Minute) {
			rl.perToken.sweep()
			rl.perClient.sweep()
		}
	}()

	srv := &http.Server{
		Addr:              cfg.listen,
		Handler:           rl.routes(),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      20 * time.Second,
		IdleTimeout:       2 * time.Minute,
		ErrorLog:          logger,
	}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	go func() {
		<-ctx.Done()
		shutdown, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		srv.Shutdown(shutdown)
	}()

	logger.Printf("SipPhone push relay on %s: topic %s, team %s, key %s", cfg.listen, cfg.topic, cfg.teamID, cfg.keyID)
	if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		logger.Fatal(err)
	}
	logger.Print("stopped")
}

func runHealthcheck(listen string) int {
	_, port, err := net.SplitHostPort(listen)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	client := &http.Client{Timeout: 3 * time.Second}
	resp, err := client.Get("http://127.0.0.1:" + port + "/healthz")
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		fmt.Fprintln(os.Stderr, "healthz:", resp.Status)
		return 1
	}
	return 0
}
