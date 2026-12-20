#!/usr/bin/env bash
# INFO: unbound autoconfig script for arch based
set -Eeuo pipefail

# INFO: Installation paths
UNBOUND_DIR="/etc/unbound"
DNSSEC_DIR="${UNBOUND_DIR}/dnssec"
CONFIG="${UNBOUND_DIR}/unbound.conf"
ROOT_HINTS="${UNBOUND_DIR}/root.hints"
ROOT_KEY="${DNSSEC_DIR}/root.key"

# INFO: Require root privileges
if [[ "${EUID}" -ne 0 ]]; then
    echo "ERROR: Execute with sudo: sudo $0"
    exit 1
fi

# INFO: Verify required commands
for cmd in pacman curl systemctl runuser awk; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "ERROR: Missing command: $cmd"
        exit 1
    fi
done

echo "=========================================="
echo "          UNBOUND DNS INSTALLER"
echo "=========================================="

# INFO: Install packages
echo "[1/9] Installing packages..."

pacman -S --needed --noconfirm \
    unbound \
    curl \
    ldns

# INFO: Verify Unbound system user
if ! id unbound >/dev/null 2>&1; then
    echo "ERROR: Unbound system user does not exist."
    exit 1
fi

# INFO: Create directories
echo "[2/9] Creating directories..."

install -d -o root -g root -m 755 "$UNBOUND_DIR"
install -d -o unbound -g unbound -m 750 "$DNSSEC_DIR"

# INFO: Backup previous configuration
echo "[3/9] Backing up existing configuration..."

BACKUP_DIR="${UNBOUND_DIR}/backup-$(date +%Y%m%d-%H%M%S)"

install -d -o root -g root -m 700 "$BACKUP_DIR"

for file in "$CONFIG" "$ROOT_HINTS" "$ROOT_KEY"; do
    if [[ -f "$file" ]]; then
        cp -a "$file" "$BACKUP_DIR/"
    fi
done

# INFO: Download root hints
echo "[4/9] Downloading root hints..."

TEMP_HINTS="$(mktemp "${UNBOUND_DIR}/.root-hints.XXXXXX")"

cleanup() {
    rm -f "${TEMP_HINTS:-}"
}

trap cleanup EXIT

if ! curl \
    --fail \
    --silent \
    --show-error \
    --location \
    --retry 3 \
    --retry-delay 2 \
    https://www.internic.net/domain/named.cache \
    -o "$TEMP_HINTS"; then

    echo "ERROR: Failed to download root hints."
    exit 1
fi

# INFO: Validate root hints independently of optional DNS class fields
ROOT_NS_COUNT="$(
    awk '
        $1 == "." {
            for (i = 2; i <= NF; i++) {
                if (toupper($i) == "NS") {
                    count++
                    break
                }
            }
        }
        END {
            print count + 0
        }
    ' "$TEMP_HINTS"
)"

if [[ "$ROOT_NS_COUNT" -lt 13 ]]; then
    echo "ERROR: Invalid root hints file."
    echo "Found root NS records: $ROOT_NS_COUNT"
    echo "Expected at least 13."
    echo
    echo "Downloaded file preview:"
    head -30 "$TEMP_HINTS"
    exit 1
fi

# INFO: Install validated root hints
install -o root -g root -m 644 "$TEMP_HINTS" "$ROOT_HINTS"

rm -f "$TEMP_HINTS"
TEMP_HINTS=""

echo "Root NS records found: $ROOT_NS_COUNT"

# INFO: Initialize DNSSEC trust anchor
echo "[5/9] Initializing DNSSEC trust anchor..."

if [[ -f "$ROOT_KEY" ]]; then
    chown unbound:unbound "$ROOT_KEY"
    chmod 640 "$ROOT_KEY"
fi

if ! runuser -u unbound -- \
    unbound-anchor -a "$ROOT_KEY"; then

    if [[ ! -s "$ROOT_KEY" ]]; then
        echo "ERROR: Failed to initialize DNSSEC trust anchor."
        exit 1
    fi

    echo "WARNING: Trust anchor update failed; retaining existing key."
fi

if [[ ! -s "$ROOT_KEY" ]]; then
    echo "ERROR: DNSSEC trust anchor was not created."
    exit 1
fi

chown unbound:unbound "$ROOT_KEY"
chmod 640 "$ROOT_KEY"

# INFO: Create Unbound configuration
echo "[6/9] Creating unbound.conf..."

cat > "$CONFIG" <<EOF
server:

    # INFO: Network interfaces
    interface: 127.0.0.1
    interface: ::1
    port: 53

    # INFO: Access control
    access-control: 127.0.0.0/8 allow
    access-control: ::1 allow
    access-control: 0.0.0.0/0 refuse
    access-control: ::/0 refuse

    # INFO: Disable chroot
    chroot: ""

    # INFO: Privilege separation
    username: "unbound"
    directory: "/etc/unbound"

    # INFO: Root DNS servers
    root-hints: "$ROOT_HINTS"

    # INFO: DNSSEC validation
    module-config: "validator iterator"
    auto-trust-anchor-file: "$ROOT_KEY"
    val-permissive-mode: no

    # INFO: DNS security
    harden-glue: yes
    harden-dnssec-stripped: yes
    harden-referral-path: yes
    harden-algo-downgrade: yes
    harden-large-queries: yes
    harden-short-bufsize: yes

    # INFO: Privacy
    qname-minimisation: yes
    qname-minimisation-strict: no
    hide-identity: yes
    hide-version: yes
    minimal-responses: yes

    # INFO: Cache
    prefetch: yes
    prefetch-key: yes
    cache-min-ttl: 0
    cache-max-ttl: 86400
    cache-max-negative-ttl: 3600
    msg-cache-size: 64m
    rrset-cache-size: 128m

    # INFO: Performance
    num-threads: 2
    edns-buffer-size: 1232

    # INFO: DNS protocols
    do-ip4: yes
    do-ip6: yes
    do-udp: yes
    do-tcp: yes
    do-daemonize: no

    # INFO: Localhost queries
    do-not-query-localhost: no

    # INFO: Logging
    verbosity: 1
    use-syslog: yes
    log-queries: no
    log-replies: no
    log-servfail: yes
EOF

chown root:root "$CONFIG"
chmod 644 "$CONFIG"

# INFO: Verify configuration
echo "[7/9] Checking configuration..."

if ! unbound-checkconf "$CONFIG"; then
    echo "ERROR: Invalid Unbound configuration."
    exit 1
fi

# INFO: Verify directory permissions
chown root:root "$UNBOUND_DIR"
chmod 755 "$UNBOUND_DIR"

chown unbound:unbound "$DNSSEC_DIR"
chmod 750 "$DNSSEC_DIR"

chown unbound:unbound "$ROOT_KEY"
chmod 640 "$ROOT_KEY"

# INFO: Enable and start systemd service
echo "[8/9] Enabling Unbound service..."

systemctl daemon-reload
systemctl enable unbound.service

if ! systemctl restart unbound.service; then
    echo "ERROR: Failed to start Unbound."
    journalctl -u unbound.service -n 50 --no-pager
    exit 1
fi

# INFO: Verify service
echo "[9/9] Verifying installation..."

if ! systemctl is-active --quiet unbound.service; then
    echo "ERROR: Unbound is not running."
    journalctl -u unbound.service -n 50 --no-pager
    exit 1
fi

echo
echo "=========================================="
echo "          INSTALLATION COMPLETED"
echo "=========================================="
echo
echo "Configuration: $CONFIG"
echo "Root hints:    $ROOT_HINTS"
echo "DNSSEC key:    $ROOT_KEY"
echo "Backup:        $BACKUP_DIR"
echo "Chroot:        Disabled"
echo "DNSSEC:        Enabled"
echo "Service:       Active"
echo
echo "Test DNS:"
echo "  drill @127.0.0.1 cloudflare.com"
echo
echo "Test DNSSEC:"
echo "  drill @127.0.0.1 cloudflare.com +dnssec"
echo
echo "Test invalid DNSSEC:"
echo "  drill @127.0.0.1 dnssec-failed.org"
echo
echo "Logs:"
echo "  journalctl -u unbound -f"
echo
