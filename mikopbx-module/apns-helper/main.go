// apns-send: sends one push to Apple's APNs over HTTP/2, for PBXs whose PHP/libcurl lacks HTTP/2.
//
// Usage: APNS_JWT=<provider token> apns-send <host> <device token> <topic> < payload.json
// Prints the HTTP status code on the first line and the response body after it.
// Exit status 0 when APNs answered (whatever the status), 1 on a connection or usage error.
package main

import (
	"bytes"
	"fmt"
	"io"
	"net/http"
	"os"
	"regexp"
	"time"
)

var (
	hostRe  = regexp.MustCompile(`^api(\.sandbox)?\.push\.apple\.com$`)
	tokenRe = regexp.MustCompile(`^[0-9a-fA-F]{32,200}$`)
)

func main() {
	if len(os.Args) != 4 || !hostRe.MatchString(os.Args[1]) || !tokenRe.MatchString(os.Args[2]) {
		fmt.Fprintln(os.Stderr, "usage: APNS_JWT=... apns-send <api[.sandbox].push.apple.com> <device token> <topic> < payload")
		os.Exit(1)
	}
	host, token, topic := os.Args[1], os.Args[2], os.Args[3]
	jwt := os.Getenv("APNS_JWT")
	payload, err := io.ReadAll(io.LimitReader(os.Stdin, 5000))
	if err != nil || jwt == "" {
		fmt.Fprintln(os.Stderr, "missing payload or APNS_JWT")
		os.Exit(1)
	}

	req, _ := http.NewRequest("POST", "https://"+host+"/3/device/"+token, bytes.NewReader(payload))
	req.Header.Set("authorization", "bearer "+jwt)
	req.Header.Set("apns-topic", topic)
	req.Header.Set("apns-push-type", "voip")
	req.Header.Set("apns-priority", "10")
	req.Header.Set("apns-expiration", "0")
	req.Header.Set("content-type", "application/json")

	// Go's client negotiates HTTP/2 over TLS (ALPN h2) by itself.
	client := &http.Client{Timeout: 6 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 5000))
	fmt.Printf("%d\n%s", resp.StatusCode, body)
}
