# SipPhone push relay

A small server that sends SipPhone's incoming-call pushes (Apple VoIP pushes) for any MikoPBX
running the ModuleSipPhonePush module. It holds the app's APNs auth key (`.p8`), so PBX owners
don't need it: the module posts each push here and the relay passes it on to Apple.

- **Private by design.** The PBX encrypts the caller's number and name for the phone, with a key
  derived from the extension's SIP password (which only the PBX and the phone know). The relay,
  and Cloudflare in front of it, only see the device token, the call id and the time. The relay
  refuses requests that carry caller details in clear text, and the app ignores pushes it can't
  decrypt, so the relay can't be used to make a phone ring with a fake call.
- **Open, with limits.** Any PBX can use it without signing up. It only sends pushes for
  SipPhone's topic (`com.royhoshen2023.sipphone.voip`), and limits each device token (burst 10,
  then 20 a minute) and each PBX address (burst 100, then 300 a minute).
- **Keeps nothing.** No database. It logs one line per push: environment, the first 8 characters
  of the device token, call or cancel, Apple's answer and the time it took.
- **Small.** One static Go binary, standard library only, on an empty image (about 10 MB),
  running as an unprivileged user on a read-only filesystem. Any machine with Docker will do,
  including a home server: the Cloudflare Tunnel connects out, so no ports are opened.

## Set up

You need Docker (with Compose), a Cloudflare account and a domain whose DNS is on Cloudflare.
On a Synology NAS, follow [Synology NAS](#synology-nas-container-manager) below instead of steps 2, 4 and 5.

1. **APNs key.** Use the key you already have, or make one: [Apple Developer → Keys](https://developer.apple.com/account/resources/authkeys/list)
   → **+** → tick **Apple Push Notifications service (APNs)** → Configure → **Sandbox & Production**
   → Save → Download (Apple lets you download it once). Note its **Key ID**.
2. **Get this folder.**
   ```bash
   git clone https://github.com/royhoshen2023/sip-client-ios.git && cd sip-client-ios/push-relay
   ```
3. **Cloudflare Tunnel.** In the Cloudflare dashboard: **Zero Trust → Networks → Tunnels → Create a
   tunnel → Cloudflared**, name it (e.g. `sipphone-push`), and copy the token from the install
   command it shows (the long string after `--token`). You don't need to install anything it lists.
   Then, under the tunnel's **Public Hostname** (or **Published application routes**), add:
   - Subdomain `push`, your domain, so the address is `push.<your domain>`
   - Service type **HTTP**, URL **`relay:8080`**
4. **Settings.**
   ```bash
   cp .env.example .env
   ```
   Edit `.env` (git ignores it) and fill in three values:
   - `APNS_KEY_ID`: from step 1.
   - `APNS_KEY`: the key itself, on one line. This prints it that way:
     ```bash
     grep -v -- ----- ~/Downloads/AuthKey_XXXXXXXXXX.p8 | tr -d '\n'; echo
     ```
   - `TUNNEL_TOKEN`: from step 3.

   `APNS_TEAM_ID` is already SipPhone's.
5. **Start.**
   ```bash
   docker compose up -d --build
   ```
6. **Check.** From any machine:
   ```bash
   curl https://push.<your domain>/healthz
   ```
   It answers `ok`. `docker compose logs -f relay` shows each push as it goes out.

SipPhone's relay is `https://push.hkb57.link`, the module's default (1.5.0 and later). A relay at
another address goes in the module's **Relay address** field.

**Cloudflare security settings:** PBXs are scripts, not browsers, so they can't pass a challenge.
Leave **Bot Fight Mode** off for this domain (Security → Bots), or add a WAF custom rule that skips
it for the relay's hostname. Otherwise pushes fail with HTTP 403 in the PBX's log.

### Synology NAS (Container Manager)

1. **Files.** On your computer, download this repository (GitHub → **Code → Download ZIP**) and unzip
   it. In File Station, make a folder such as `docker/SipPush` and upload into it everything in
   `push-relay/`: `Dockerfile`, `go.mod`, the five `.go` files (the image build runs the tests) and
   `docker-compose.yml` (you may name it `compose.yaml`).
2. **Values.** On your computer, make a plain text file `env.txt` with three lines (step 4 above says
   where each comes from):
   ```
   APNS_KEY_ID=ABC123DEFG
   APNS_KEY=MIGTAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBHkwdwIBAQQg...
   TUNNEL_TOKEN=eyJhIjoi...
   ```
   For `APNS_KEY`, open the `.p8` file in a text editor and join the lines between `BEGIN` and `END`
   into one, without spaces. Upload `env.txt` to the folder, then rename it to `.env` in File Station
   (right-click → Rename). Your Mac's Finder hides names that start with a dot, which is why it's
   renamed on the NAS. Instead of `.env` you can also put the values straight into the compose file,
   in place of `${APNS_KEY_ID:-}` and the others.
3. **Start.** Container Manager → **Project → Create**. Name it `sippush`, set the path to the folder,
   and choose to use the existing compose file. Skip the web portal and finish. The first build takes a
   minute or two, then both containers run.
4. **Check.** Container Manager → **Container → sippush-relay-1 → Log** shows
   `SipPhone push relay on :8080…` when it's running, or names the missing value. Then run
   `curl https://push.<your domain>/healthz` from any computer.

After changing a value, build the project again (in the project's **Action** menu) so the containers
are recreated with it. A plain restart keeps the old values.

## Update

```bash
git pull && docker compose up -d --build
```

On a Synology, upload the new files and build the project again.

## Optional: a second limit at Cloudflare

In the domain's **Security → WAF → Rate limiting rules**, add a rule for the hostname
`push.<your domain>` and path `/v1/push`, e.g. 100 requests per 10 seconds per IP → Block (the
free plan allows one such rule). It stops floods before they reach your machine.

## API (what the module sends)

`POST /v1/push` with JSON:

| Field | Value |
| --- | --- |
| `token` | The phone's VoIP push token, hex (from the `pn-prid` in its SIP registration) |
| `environment` | `production` (App Store and TestFlight builds) or `sandbox` (Xcode builds) |
| `type` | `call` or `cancel` |
| `callId` | The PBX call id (1–64 of `A-Z a-z 0-9 . _ -`), to match a cancel to its call |
| `enc` | Base64 of AES-256-GCM nonce (12 bytes) ‖ ciphertext ‖ tag (16 bytes) |

Any other field is refused. The answer is Apple's: the same HTTP status and `{"reason": "…"}`
(e.g. `410 {"reason":"Unregistered"}`), `{}` on success, `400 BadRequest: …` for a malformed
request, `429 TooManyRequests` over a limit, and `502 APNsUnreachable` if Apple can't be reached.

The phone receives `{"aps":{},"v":1,"type":…,"callId":…,"enc":…}`.

**Encryption.** Key = HKDF-SHA256(input = the extension's SIP password, no salt,
info = `SipPhone push v1`, 32 bytes). The plaintext is JSON:
`{"caller","callerName","extension","type","callId","sentAt"}`, `sentAt` in Unix seconds. The
app accepts it only if it decrypts with its own password, `type` and `callId` match the push, and
`sentAt` is within 10 minutes of the phone's clock. Anything else is ended at once without ringing.

`GET /healthz` answers `ok`.

## Settings

| Variable | Default | |
| --- | --- | --- |
| `APNS_KEY_ID` | (required) | The key's ID |
| `APNS_KEY` | (required, or the file below) | The `.p8` file's contents: PEM, or its base64 lines joined into one |
| `APNS_KEY_FILE` | `/run/secrets/apns_key` | Read when `APNS_KEY` is empty. To use a file, mount it there and make it readable by user 65534 |
| `APNS_TEAM_ID` | `XPW47L5J64` | SipPhone's Apple team ID |
| `APNS_TOPIC` | `com.royhoshen2023.sipphone.voip` | The app's bundle ID plus `.voip` |
| `TOKEN_BURST`, `TOKEN_PER_MINUTE` | 10, 20 | Pushes per device token (0 a minute turns it off) |
| `CLIENT_BURST`, `CLIENT_PER_MINUTE` | 100, 300 | Pushes per PBX address |
| `CLIENT_IP_HEADER` | (none; compose sets `CF-Connecting-IP`) | Header with the PBX's address |
| `LISTEN` | `:8080` | |

## Develop

```bash
go test ./...
```

The tests run a fake APNs and check the headers, the provider token's signature, validation,
Apple's answers and the limits. `docker build` runs them too.
