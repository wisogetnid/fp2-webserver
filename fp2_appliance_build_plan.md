# Declarative PostmarketOS Appliance Build Plan (Fairphone 2)

This document specifies the pipeline and configuration architecture to build and deploy an **immutable, observable, and internet-ready** appliance on a Fairphone 2 running postmarketOS (Alpine-based, OpenRC).

All configurations—including Wi-Fi credentials, power optimizations, hardware tuning, observability exporters, web server content, and ingress tunnel definitions—are declaratively synthesized into a local Alpine package (`aport`) during image generation with `pmbootstrap`.

---

## 1. System Architecture

```text
                          [ Host Build Machine ]
                                    │
           .env (Secrets) + aports/fp2-server (APKBUILD + Configs)
                                    │
             pmbootstrap build & export (Alpine Linux / armv7)
                                    │ Fastboot
                                    ▼
                         [ Fairphone 2 (FP2) ]
┌────────────────────────────────────────────────────────────────────────┐
│ postmarketOS (Alpine Edge/v24.06, OpenRC, read-wear optimized)        │
│                                                                        │
│ ┌──────────────────┐ ┌──────────────────┐ ┌──────────────────────────┐ │
│ │ NetworkManager   │ │   UPower / HW    │ │      Avahi mDNS          │ │
│ │ Auto Wi-Fi       │ │ Ignore Low Batt  │ │ fairphone-fp2.local      │ │
│ │ Powersave off    │ │ Display Blanked  │ │                          │ │
│ └──────────────────┘ └──────────────────┘ └──────────────────────────┘ │
│                                                                        │
│ ┌───────────────────────────────────────┐ ┌──────────────────────────┐ │
│ │               Nginx                   │ │ prometheus-node-exporter │ │
│ │  - /          -> Static Blog / Site   │ │  - :9100/metrics         │ │
│ │  - /healthz   -> JSON Health Probe    │ │  - CPU, RAM, Disk, Temp  │ │
│ │  - /metrics   -> Proxied or Internal  │ │    (node_thermal_zone)   │ │
│ └──────────────────┬────────────────────┘ └──────────────────────────┘ │
│                    │                                                   │
│                    ▼                                                   │
│   ┌─────────────────────────────────┐                                  │
│   │ Tunnel Ingress (Cloudflare /    │                                  │
│   │ Pinggy / Tailscale / SSH)       │ ───► Encrypted Public Tunnel     │
│   └─────────────────────────────────┘      (https://blog.yourdomain)   │
└────────────────────────────────────────────────────────────────────────┘
```

---

## 2. Directory Structure

```text
fp2-appliance/
├── .env.example
├── .gitignore
├── Makefile
├── build.sh
├── deploy.sh
└── aports/
    └── fp2-server/
        ├── APKBUILD
        ├── configs/
        │   ├── avahi-daemon.conf
        │   ├── cloudflared.yml.template
        │   ├── nginx.conf
        │   ├── upower.conf
        │   └── wifi.nmconnection.template
        ├── init.d/
        │   ├── cloudflared.initd
        │   └── fp2-hw-tuning.initd
        ├── scripts/
        │   └── fp2-healthcheck.sh
        └── www/
            ├── index.html
            ├── style.css
            └── favicon.ico
```

---

## 3. Secrets & Environment Configuration

### `.env.example`
Store local Wi-Fi and Tunnel credentials outside version control:

```bash
# Wi-Fi Configuration
WIFI_SSID="MyHomeNetwork"
WIFI_PSK="SuperSecretPassphrase"

# Hostname & Domain
APPLIANCE_HOSTNAME="fairphone-fp2"

# Ingress Tunnel (Cloudflare Tunnel Token or Pinggy Token)
# Leave empty if using local access only initially
CLOUDFLARE_TUNNEL_TOKEN=""
```

### `.gitignore`
```gitignore
.env
.pmbootstrap/
build-staging/
/tmp/postmarketOS-export/
*.img
```

---

## 4. Alpine Package Definition (`aports/fp2-server/APKBUILD`)

This APK packages all configs, services, and assets into an immutable Alpine package installed during image generation.

```bash
# Maintainer: FP2 Appliance Team <root@fairphone-fp2.local>
pkgname=fp2-server
pkgver=1.1.0
pkgrel=0
pkgdesc="Observable Fairphone 2 Web Appliance Configuration"
url="https://github.com/local/fp2-webserver"
arch="armv7"
license="MIT"
depends="
    nginx
    networkmanager
    networkmanager-wifi
    prometheus-node-exporter
    avahi
    dbus
    curl
    jq
    tzdata
"
options="!check"

source="
    configs/wifi.nmconnection
    configs/upower.conf
    configs/nginx.conf
    configs/avahi-daemon.conf
    configs/cloudflared.yml
    init.d/cloudflared.initd
    init.d/fp2-hw-tuning.initd
    scripts/fp2-healthcheck.sh
    www/index.html
    www/style.css
"

package() {
    # 1. Wi-Fi Configuration (0600 root:root for secret safety)
    install -Dm600 "$srcdir"/configs/wifi.nmconnection \
        "$pkgdir"/etc/NetworkManager/system-connections/default-wifi.nmconnection

    # 2. Power & Hardware Tuning (Battery-less running + low wear)
    install -Dm644 "$srcdir"/configs/upower.conf \
        "$pkgdir"/etc/UPower/UPower.conf
    install -Dm755 "$srcdir"/init.d/fp2-hw-tuning.initd \
        "$pkgdir"/etc/init.d/fp2-hw-tuning

    # 3. Nginx Web Server & Static Site
    install -Dm644 "$srcdir"/configs/nginx.conf \
        "$pkgdir"/etc/nginx/nginx.conf
    mkdir -p "$pkgdir"/var/www/localhost/htdocs
    install -Dm644 "$srcdir"/www/index.html \
        "$pkgdir"/var/www/localhost/htdocs/index.html
    install -Dm644 "$srcdir"/www/style.css \
        "$pkgdir"/var/www/localhost/htdocs/style.css

    # 4. Observability & Health Probing
    install -Dm755 "$srcdir"/scripts/fp2-healthcheck.sh \
        "$pkgdir"/usr/local/bin/fp2-healthcheck

    # 5. mDNS Local Discovery
    install -Dm644 "$srcdir"/configs/avahi-daemon.conf \
        "$pkgdir"/etc/avahi/avahi-daemon.conf

    # 6. Cloudflare Tunnel Ingress Service
    install -Dm600 "$srcdir"/configs/cloudflared.yml \
        "$pkgdir"/etc/cloudflared/config.yml
    install -Dm755 "$srcdir"/init.d/cloudflared.initd \
        "$pkgdir"/etc/init.d/cloudflared
}
```

---

## 5. Configuration & Service Files

### A. Wi-Fi Configuration (`configs/wifi.nmconnection.template`)
Disables power-saving mode on the bcmdhd Wi-Fi chip to prevent latency spikes or drops when running headless:

```ini
[connection]
id=DefaultWiFi
uuid=a1b2c3d4-e5f6-7a8b-9c0d-1e2f3a4b5c6d
type=wifi
interface-name=wlan0
autoconnect=true
autoconnect-priority=100

[wifi]
mode=infrastructure
ssid=${WIFI_SSID}
powersave=2

[wifi-security]
key-mgmt=wpa-psk
psk=${WIFI_PSK}

[ipv4]
method=auto

[ipv6]
method=auto
```

### B. Hardware & Power Tuning (`configs/upower.conf` & `init.d/fp2-hw-tuning.initd`)

#### `configs/upower.conf`
```ini
[UPower]
EnablePercentageRelative=false
IgnoreLowBattery=true
CriticalPowerAction=Nothing
```

#### `init.d/fp2-hw-tuning.initd`
Blanks the LCD backlight immediately on boot to reduce power draw, thermals, and prevent display burn-in:
```bash
#!/sbin/openrc-run
description="FP2 Headless Hardware & Thermal Optimization"

depend() {
    after localmount
}

start() {
    ebegin "Applying Fairphone 2 headless tuning"
    # Turn off LCD backlight
    for bl in /sys/class/backlight/*; do
        [ -e "$bl/brightness" ] && echo 0 > "$bl/brightness"
    done

    # Set CPU governor to ondemand/powersave for cool operation
    for gov in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
        [ -e "$gov" ] && echo "ondemand" > "$gov"
    done
    eend 0
}
```

### C. Nginx Web Server Configuration (`configs/nginx.conf`)
Includes security headers, asset caching, a live JSON `/healthz` probe, and internal Prometheus `/metrics` proxying:

```nginx
user nginx;
worker_processes auto;
pcre_jit on;
error_log /var/log/nginx/error.log warn;

events {
    worker_connections 256;
}

http {
    include /etc/nginx/mime.types;
    default_type application/octet-stream;
    
    sendfile on;
    tcp_nopush on;
    keepalive_timeout 65;
    gzip on;
    gzip_types text/plain text/css application/json application/javascript text/xml;

    server {
        listen 80 default_server;
        listen [::]:80 default_server;
        server_name _;

        root /var/www/localhost/htdocs;
        index index.html;

        # Security Headers
        add_header X-Content-Type-Options "nosniff" always;
        add_header X-Frame-Options "SAMEORIGIN" always;
        add_header Referrer-Policy "strict-origin-when-cross-origin" always;

        # Static blog / homepage
        location / {
            try_files $uri $uri/ =404;
        }

        # Observable Health Check Endpoint (JSON)
        location /healthz {
            default_type application/json;
            return 200 '{"status":"ok","appliance":"fairphone2","version":"1.1.0"}';
        }

        # Expose Node-Exporter metrics internally or to tunnel
        location /metrics {
            proxy_pass http://127.0.0.1:9100/metrics;
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
        }
    }
}
```

### D. Health Check & Diagnostics (`scripts/fp2-healthcheck.sh`)
Lightweight CLI tool for instant diagnostics over SSH:

```bash
#!/bin/sh
set -e

TEMP=$(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null || echo "N/A")
[ "$TEMP" != "N/A" ] && TEMP_C=$(awk "BEGIN {print $TEMP/1000}") || TEMP_C="N/A"
UPTIME=$(uptime | awk -F'( |,|:)+' '{if ($7=="min") print $6" mins"; else print $6"h "$7"m"}')
MEM_FREE=$(free -h | awk '/Mem:/ {print $4 "/" $2}')
IP_ADDR=$(ip -4 addr show wlan0 2>/dev/null | awk '/inet / {print $2}' | cut -d/ -f1)

cat <<EOF
================ FP2 APPLIANCE STATUS ================
 Hostname    : $(hostname)
 IP (wlan0)  : ${IP_ADDR:-Disconnected}
 Uptime      : $UPTIME
 Core Temp   : ${TEMP_C}°C
 Memory Free : $MEM_FREE
 Services    :
   - Nginx          : $(rc-service nginx status 2>&1 | grep -q "started" && echo "UP" || echo "DOWN")
   - Node Exporter  : $(rc-service node-exporter status 2>&1 | grep -q "started" && echo "UP" || echo "DOWN")
   - Cloudflared    : $(rc-service cloudflared status 2>&1 | grep -q "started" && echo "UP" || echo "DISABLED/DOWN")
======================================================
EOF
```

### E. mDNS Zero-Config LAN Discovery (`configs/avahi-daemon.conf`)
Enables immediate access via `http://fairphone-fp2.local` without needing to find the IP address:

```ini
[server]
host-name=fairphone-fp2
use-ipv4=yes
use-ipv6=yes
check-response-ttl=no
use-iff-running=yes

[publish]
publish-addresses=yes
publish-hinfo=yes
publish-workstation=no
publish-domain=yes
```

### F. Ingress & Tunnel Integration (`configs/cloudflared.yml.template` & `init.d/cloudflared.initd`)

#### `configs/cloudflared.yml.template`
```yaml
tunnel: ${CLOUDFLARE_TUNNEL_TOKEN}
credentials-file: /etc/cloudflared/cert.json
ingress:
  - hostname: blog.yourdomain.com
    service: http://localhost:80
  - service: http_status:404
```

#### `init.d/cloudflared.initd`
```bash
#!/sbin/openrc-run
description="Cloudflare Tunnel Ingress Daemon"

command="/usr/bin/cloudflared"
command_args="tunnel --no-autoupdate run"
command_background="yes"
pidfile="/run/cloudflared.pid"

depend() {
    need net
    after networkmanager
}

start_pre() {
    # Skip if token is not populated
    if [ -z "${CLOUDFLARE_TUNNEL_TOKEN}" ] && ! grep -q "tunnel:" /etc/cloudflared/config.yml 2>/dev/null; then
        ewarn "Cloudflare tunnel token not configured, skipping cloudflared startup."
        return 1
    fi
}
```

---

## 6. Automated Build & Deploy Pipeline

### `build.sh`
Performs secret templating into a clean staging tree and triggers `pmbootstrap`:

```bash
#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APORTS_DIR="$ROOT_DIR/aports"
STAGING_DIR="$ROOT_DIR/build-staging/fp2-server"

# 1. Load environment variables
if [ -f "$ROOT_DIR/.env" ]; then
    # shellcheck disable=SC1091
    source "$ROOT_DIR/.env"
else
    echo "ERROR: .env file not found. Copy .env.example to .env and fill in Wi-Fi details."
    exit 1
fi

echo "==> Preparing build staging directory..."
rm -rf "$STAGING_DIR"
mkdir -p "$STAGING_DIR/configs" "$STAGING_DIR/init.d" "$STAGING_DIR/scripts" "$STAGING_DIR/www"

# 2. Template secrets into configurations
envsubst '${WIFI_SSID} ${WIFI_PSK}' \
    < "$APORTS_DIR/fp2-server/configs/wifi.nmconnection.template" \
    > "$STAGING_DIR/configs/wifi.nmconnection"

envsubst '${CLOUDFLARE_TUNNEL_TOKEN}' \
    < "$APORTS_DIR/fp2-server/configs/cloudflared.yml.template" \
    > "$STAGING_DIR/configs/cloudflared.yml"

# Copy static assets and scripts
cp "$APORTS_DIR/fp2-server/APKBUILD" "$STAGING_DIR/"
cp "$APORTS_DIR/fp2-server/configs/upower.conf" "$STAGING_DIR/configs/"
cp "$APORTS_DIR/fp2-server/configs/nginx.conf" "$STAGING_DIR/configs/"
cp "$APORTS_DIR/fp2-server/configs/avahi-daemon.conf" "$STAGING_DIR/configs/"
cp "$APORTS_DIR/fp2-server/init.d/"* "$STAGING_DIR/init.d/"
cp "$APORTS_DIR/fp2-server/scripts/"* "$STAGING_DIR/scripts/"
cp "$APORTS_DIR/fp2-server/www/"* "$STAGING_DIR/www/"

# 3. Configure pmbootstrap
echo "==> Registering local aports repository in pmbootstrap..."
pmbootstrap config aports_custom "$ROOT_DIR/build-staging"

# 4. Compile APK package
echo "==> Building fp2-server Alpine package..."
pmbootstrap build fp2-server --force

# 5. Synthesize rootfs with required services enabled
echo "==> Baking postmarketOS appliance rootfs image..."
pmbootstrap install \
    --add=fp2-server,nginx,networkmanager,prometheus-node-exporter,avahi,dbus \
    --enable-services=fp2-hw-tuning,networkmanager,nginx,node-exporter,avahi-daemon,local \
    --wipe

# 6. Export boot & rootfs artifacts
echo "==> Exporting deployment images..."
pmbootstrap export

echo "==> Build complete! Run ./deploy.sh to flash to hardware."
```

### `deploy.sh`
```bash
#!/usr/bin/env bash
set -euo pipefail

EXPORT_PATH="/tmp/postmarketOS-export"

echo "=================================================="
echo " Fairphone 2 Appliance Automated Deployment Pipeline"
echo "=================================================="
echo "1. Connect Fairphone 2 via USB."
echo "2. Boot into Fastboot mode (Hold Volume Down + Power)."
read -rp "Press [Enter] when the phone is in fastboot mode..."

if ! fastboot devices | grep -q "fastboot"; then
    echo "ERROR: No fastboot device detected. Check USB connection."
    exit 1
fi

echo "==> Flashing lk2nd bootloader..."
fastboot flash boot "$EXPORT_PATH/lk2nd.img"

echo "==> Flashing appliance rootfs to userdata partition..."
fastboot flash userdata "$EXPORT_PATH/fairphone-fp2.img"

echo "==> Rebooting node..."
fastboot reboot

echo ""
echo "=================================================="
echo " Deployment successful!"
echo " The appliance will boot, connect to Wi-Fi, and become available at:"
echo "   - Web Site : http://fairphone-fp2.local"
echo "   - Health   : http://fairphone-fp2.local/healthz"
echo "   - Metrics  : http://fairphone-fp2.local/metrics"
echo "   - SSH      : ssh user@fairphone-fp2.local"
echo "=================================================="
```

---

## 7. Observability & Telemetry Matrix

| Signal | Endpoint / Source | Metric / Purpose | Alert / Investigation Value |
|---|---|---|---|
| **Health** | `GET /healthz` | HTTP 200 JSON `{ "status": "ok" }` | Basic ping/uptime verification probe |
| **Thermals** | `node_thermal_zone_temp` | Qualcomm MSM8974 SoC core temp | Prevent thermal throttling in enclosed cases |
| **HTTP Traffic** | Nginx access/error logs | p95 latency, 4xx/5xx error rates | Detect traffic surges or tunnel issues |
| **Memory** | `node_memory_MemAvailable_bytes` | Available RAM (2GB total) | Prevent OOM kills on memory-constrained armv7 |
| **Storage** | `node_filesystem_avail_bytes` | Free eMMC disk capacity | Ensure logging does not fill flash partition |
| **Hardware** | `fp2-healthcheck` CLI | Instant terminal summary | On-device SSH diagnostic triage |

---

## 8. Operational Runbook

### First Boot Verification
1. **Check local LAN resolution**:
   ```bash
   ping fairphone-fp2.local
   ```
2. **Verify web & health endpoint**:
   ```bash
   curl -i http://fairphone-fp2.local/healthz
   ```
3. **Verify Prometheus metrics**:
   ```bash
   curl -s http://fairphone-fp2.local/metrics | grep node_cpu_seconds_total
   ```
4. **SSH into the appliance**:
   ```bash
   ssh user@fairphone-fp2.local
   fp2-healthcheck
   ```

### Ingress Alternatives
- **Pinggy (Instant, Zero Setup)**:
  ```bash
  ssh -p 443 -R0:localhost:80 a.pinggy.io
  ```
- **Cloudflare Tunnel (Custom Domain)**:
  Set `CLOUDFLARE_TUNNEL_TOKEN` in `.env`, run `./build.sh` and `./deploy.sh`. The `cloudflared` OpenRC service will automatically establish the encrypted tunnel on boot.
