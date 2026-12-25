#!/usr/bin/env bash
# PAPA NET universal Linux installer v1.3.0
# Generated for Ubuntu 22.04 LTS (ubuntu:22.04); architecture: auto.
set +x +v
if [ "$(id -u)" != 0 ]; then
  if [ -f "$0" ] && command -v sudo >/dev/null 2>&1; then
    exec sudo -E bash "$0" "$@"
  fi
  echo 'PAPA NET installer: run as root or through an authorized sudo account (for example: sudo bash script.sh).' >&2
  exit 1
fi
(
  set -Eeuo pipefail
  trap 'echo "PAPA NET installation failed (exit $?, line $LINENO). Check the last progress message and any preceding errors." >&2' ERR
  umask 077
  EXPECTED_OS='ubuntu:22.04'
  EXPECTED_ARCH='auto'
  NEED_XRAY=1
  NEED_HY=0
  NEED_CERTBOT=0
  NEED_WIREGUARD=0
  NEED_NFT=0
  NEED_BBR=0
  NEED_FQ_CODEL=0
  REQUIRED_PORTS='7865/tcp 2/tcp 36963/tcp'
  PAPA_PACKAGES=('ca-certificates' 'curl' 'python3' 'iproute2' 'kmod' 'unzip')
# PAPA NET operating system compatibility layer (shared by Debian and Ubuntu).
# All detection functions are non-destructive. They only print and set variables.
papa_note() { echo "PAPA NET: $*"; }
papa_warn() { echo "PAPA NET warning: $*" >&2; }
papa_fail() { echo "PAPA NET preflight failed: $*" >&2; exit 1; }

papa_detect_os() {
  local file="${PAPA_OS_RELEASE_FILE:-/etc/os-release}"
  local ID="" VERSION_ID="" PRETTY_NAME="" VERSION_CODENAME=""
  [ -r "$file" ] || papa_fail "/etc/os-release is missing; cannot identify this Linux distribution."
  # shellcheck disable=SC1090
  . "$file"
  PAPA_OS_ID="${ID:-}"
  PAPA_OS_VERSION="${VERSION_ID:-}"
  PAPA_OS_NAME="${PRETTY_NAME:-${ID:-unknown} ${VERSION_ID:-}}"
  PAPA_OS_CODENAME="${VERSION_CODENAME:-}"
  case "$PAPA_OS_ID:$PAPA_OS_VERSION" in
    debian:12|debian:13|ubuntu:22.04|ubuntu:24.04|ubuntu:26.04)
      PAPA_OS_KEY="$PAPA_OS_ID:$PAPA_OS_VERSION" ;;
    *)
      papa_fail "unsupported operating system '${PAPA_OS_NAME}'. Supported: Debian 12, Debian 13, Ubuntu 22.04, Ubuntu 24.04, Ubuntu 26.04 (amd64 and arm64). No changes were made." ;;
  esac
  command -v apt-get >/dev/null 2>&1 || papa_fail "apt-get is required. No changes were made."
  command -v dpkg >/dev/null 2>&1 || papa_fail "dpkg is required. No changes were made."
}

papa_detect_arch() {
  local raw machine
  raw="$(dpkg --print-architecture 2>/dev/null || true)"
  [ -n "$raw" ] || raw="$(uname -m 2>/dev/null || true)"
  case "$raw" in
    amd64|x86_64) PAPA_ARCH=amd64; XRAY_ASSET=Xray-linux-64.zip; HY_ASSET=hysteria-linux-amd64 ;;
    arm64|aarch64) PAPA_ARCH=arm64; XRAY_ASSET=Xray-linux-arm64-v8a.zip; HY_ASSET=hysteria-linux-arm64 ;;
    *) papa_fail "unsupported CPU architecture '${raw:-unknown}'. Supported: amd64 (x86_64) and arm64 (aarch64). No changes were made." ;;
  esac
  machine="$(uname -m 2>/dev/null || true)"
  case "$machine" in
    x86_64|amd64) [ "$PAPA_ARCH" = amd64 ] || papa_fail "architecture mismatch: dpkg reports $raw but the kernel reports $machine." ;;
    aarch64|arm64) [ "$PAPA_ARCH" = arm64 ] || papa_fail "architecture mismatch: dpkg reports $raw but the kernel reports $machine." ;;
  esac
}

papa_verify_expected() {
  local expected_os="$1" expected_arch="${2:-auto}"
  [ "$PAPA_OS_KEY" = "$expected_os" ] || papa_fail "this script was generated for ${expected_os} but this server is ${PAPA_OS_NAME} (${PAPA_OS_KEY}). Select the matching operating system in PAPA NET and generate a new installation script. No changes were made."
  if [ "$expected_arch" != auto ] && [ "$PAPA_ARCH" != "$expected_arch" ]; then
    papa_fail "this script was generated for ${expected_arch} but this server architecture is ${PAPA_ARCH}. Generate a new script with the correct architecture. No changes were made."
  fi
}

papa_check_systemd() {
  command -v systemctl >/dev/null 2>&1 || papa_fail "systemd (systemctl) is required. Containers without systemd are not supported. No changes were made."
  [ -d /run/systemd/system ] || papa_fail "systemd is not the running init system. Containers without systemd are not supported. No changes were made."
}

papa_check_resources() {
  local mem=0 swap=0 disk=0
  if [ -r /proc/meminfo ]; then
    mem=$(awk '/^MemTotal:/{print $2}' /proc/meminfo)
    swap=$(awk '/^SwapTotal:/{print $2}' /proc/meminfo)
    mem=${mem:-0}
    swap=${swap:-0}
    if [ $((mem + swap)) -lt 131072 ]; then
      papa_fail "less than 128 MB of memory was detected. This is too small for the PAPA NET agent and protocol services. No changes were made."
    fi
    if [ $((mem + swap)) -lt 524288 ]; then
      papa_warn "limited memory detected ($(( (mem + swap) / 1024 )) MB). Installation will continue with reduced services only."
    fi
  fi
  if command -v df >/dev/null 2>&1; then
    disk=$(df -Pk / 2>/dev/null | awk 'NR==2{print $4}')
    disk=${disk:-0}
    case "$disk" in ''|*[!0-9]*) disk=0 ;; esac
    if [ "$disk" -gt 0 ] && [ "$disk" -lt 307200 ]; then
      papa_fail "less than 300 MB of free disk space is available on /. No changes were made."
    fi
    if [ "$disk" -gt 0 ] && [ "$disk" -lt 1024000 ]; then
      papa_warn "low free disk space ($((disk / 1024)) MB). At least 1 GB is recommended."
    fi
  fi
}

papa_apt_update() {
  papa_note "Refreshing APT package indexes."
  # APT output can contain private repository URLs.
  apt-get -q -o DPkg::Lock::Timeout=180 -o Dpkg::Use-Pty=0 update >/dev/null 2>&1 ||
    papa_fail "apt-get update failed (exit $?). Check network access, APT sources and package-manager locks. Run apt-get update locally for details, then rerun the installer."
}

papa_install_packages() {
  local pkg candidate missing=()
  [ "$#" -gt 0 ] || return 0
  papa_note "Checking package availability: $*."
  command -v apt-cache >/dev/null 2>&1 || papa_fail "apt-cache is required. Repair the system apt package and rerun the installer."
  for pkg in "$@"; do
    # Read to EOF so apt-cache can finish writing its version table under pipefail.
    candidate=$(LC_ALL=C apt-cache policy "$pkg" 2>/dev/null | awk '$1 == "Candidate:" && !found {print $2; found=1}') ||
      papa_fail "APT candidate lookup failed for $pkg (exit $?). Run LC_ALL=C apt-cache policy $pkg locally to diagnose the package cache, then rerun the installer."
    if [ -z "$candidate" ] || [ "$candidate" = "(none)" ]; then
      missing+=("$pkg")
    fi
  done
  if [ "${#missing[@]}" -gt 0 ]; then
    papa_fail "these packages are not available from the configured official repositories: ${missing[*]}. Enable the distribution repositories (for example Ubuntu universe for certbot) and retry. No packages were installed."
  fi
  papa_note "Installing required packages."
  DEBIAN_FRONTEND=noninteractive apt-get -qy -o DPkg::Lock::Timeout=180 -o Dpkg::Use-Pty=0 --no-install-recommends install "$@" >/dev/null 2>&1 ||
    papa_fail "apt-get install failed (exit $?). Check network access, disk space and package-manager locks. Review /var/log/apt/term.log locally, then rerun the installer."
}

papa_has_module() {
  local name="$1" rel f module
  [ -d "/sys/module/$name" ] && return 0
  rel="$(uname -r 2>/dev/null || true)"
  for f in "/lib/modules/$rel/modules.builtin" "/lib/modules/$rel/modules.builtin.modinfo"; do
    [ -r "$f" ] && grep -q "$name" "$f" && return 0
  done
  if command -v modinfo >/dev/null 2>&1 && modinfo "$name" >/dev/null 2>&1; then
    return 0
  fi
  if [ -d "/lib/modules/$rel/kernel" ]; then
    module=$(find "/lib/modules/$rel/kernel" -type f \( -name "${name}.ko" -o -name "${name}.ko.xz" -o -name "${name}.ko.zst" -o -name "${name}.ko.gz" \) -print -quit 2>/dev/null) &&
      [ -n "$module" ] && return 0
  fi
  return 1
}

papa_detect_firewall() {
  PAPA_FIREWALL=none
  PAPA_FIREWALL_DETAIL=""
  if command -v ufw >/dev/null 2>&1 && LC_ALL=C ufw status 2>/dev/null | grep '^Status: active' >/dev/null; then
    PAPA_FIREWALL=ufw
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    PAPA_FIREWALL=firewalld
  elif command -v iptables-save >/dev/null 2>&1 && iptables-save 2>/dev/null | grep '^-A ' >/dev/null; then
    PAPA_FIREWALL=iptables
  elif command -v iptables >/dev/null 2>&1 && iptables -S 2>/dev/null | grep '^-A ' >/dev/null; then
    PAPA_FIREWALL=iptables
  elif command -v nft >/dev/null 2>&1 && nft list ruleset 2>/dev/null | grep 'table ' >/dev/null; then
    PAPA_FIREWALL=nftables
  fi
}

papa_report_environment() {
  local cc_avail="" bbr=no fq=no wg=no nft=no virt=none uplinks="" count=0 compat=""
  compat="$(systemd-detect-virt 2>/dev/null || true)"
  [ -n "$compat" ] && [ "$compat" != none ] && virt="$compat"
  [ -r /proc/sys/net/ipv4/tcp_available_congestion_control ] && cc_avail=$(cat /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null || true)
  if [[ " $cc_avail " == *' bbr '* ]] || papa_has_module tcp_bbr; then bbr=yes; fi
  if [ -r /proc/sys/net/core/default_qdisc ] && [ "$(cat /proc/sys/net/core/default_qdisc 2>/dev/null)" = fq_codel ]; then fq=yes; fi
  if papa_has_module sch_fq_codel; then fq=yes; fi
  if papa_has_module wireguard; then wg=yes; fi
  if command -v nft >/dev/null 2>&1; then nft=yes; fi
  uplinks=$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="dev"){print $(i+1); break}}' | sort -u | tr '\n' ' ')
  count=$(printf '%s' "$uplinks" | wc -w)
  papa_detect_firewall
  echo "Detected operating system: $PAPA_OS_NAME ($PAPA_OS_KEY), kernel $(uname -r 2>/dev/null || echo unknown), architecture $PAPA_ARCH, virtualization $virt."
  echo "Local firewall: $PAPA_FIREWALL. Default IPv4 uplinks: ${uplinks:-none detected}."
  if [ "$count" -eq 0 ]; then
    papa_warn "no default IPv4 route detected. Network Performance and WireGuard need one unambiguous default IPv4 route."
  elif [ "$count" -gt 1 ]; then
    papa_warn "multiple default IPv4 routes detected. Network Performance and WireGuard require one unambiguous uplink."
  fi
  echo "Kernel capabilities: bbr=$bbr, fq_codel=$fq, wireguard=$wg, nftables-tool=$nft."
  if [ "${NEED_BBR:-0}" = 1 ] && [ "$bbr" != yes ]; then
    papa_warn "network performance requests BBR, but this kernel does not expose tcp_bbr. Existing network settings will be kept. PAPA NET will not replace the kernel."
  fi
  if [ "${NEED_FQ_CODEL:-0}" = 1 ] && [ "$fq" != yes ]; then
    papa_warn "network performance requests fq_codel, but the sch_fq_codel module was not found. Existing queue settings will be kept. PAPA NET will not replace the kernel or queueing setup."
  fi
  if [ "${NEED_WIREGUARD:-0}" = 1 ]; then
    if [ "$wg" != yes ]; then
      papa_warn "WireGuard was selected, but the kernel WireGuard module is not available. WireGuard will not work on this server. PAPA NET will not replace the kernel or install third-party modules. Other selected protocols continue."
    fi
    papa_warn "WireGuard uses UDP. Local listener support is checked, but external UDP reachability is not verified. Some free VPS providers block or restrict UDP."
  fi
  if [ "${NEED_HY:-0}" = 1 ]; then
    papa_warn "Hysteria2 uses UDP. Local listener support is checked, but external UDP reachability is not verified. Some free VPS providers block or restrict UDP."
  fi
  if [ "${NEED_CERTBOT:-0}" = 1 ]; then
    echo "TLS certificates: Certbot standalone needs public DNS for the configured hostname and inbound TCP port 80. Existing unrelated certificates are not changed."
  fi
  echo "Network addresses: PAPA NET does not require a public address on a local interface; NAT and cloud public IPs are supported."
}

papa_port_conflict() {
  local port="$1" protocol="$2" service="$3" flag=-ltnp binding pid
  if ! command -v ss >/dev/null 2>&1; then
    papa_warn "ss is not available yet; port $port/$protocol will be checked after iproute2 is installed."
    return 0
  fi
  [ "$protocol" != udp ] || flag=-lunp
  binding=$(ss "$flag" "sport = :$port" 2>/dev/null | tail -n +2 || true)
  if [ -n "$binding" ]; then
    pid=$(systemctl show -p MainPID --value "$service" 2>/dev/null || echo 0)
    if [ "$pid" = 0 ] || printf '%s\n' "$binding" | grep -v "pid=$pid," | grep . >/dev/null; then
      papa_fail "port $port/$protocol is already in use by another process. Stop that service or choose another port in PAPA NET, then retry. No changes were made."
    fi
  fi
}

papa_preflight_port() { papa_port_conflict "$@"; }

papa_open_port() {
  local port="$1" protocol="$2"
  case "${PAPA_FIREWALL:-none}" in
    ufw)
      LC_ALL=C ufw allow "$port/$protocol" comment 'PAPA NET' >/dev/null 2>&1 || papa_warn "could not add the UFW rule for $port/$protocol. Add it manually."
      ;;
    firewalld)
      firewall-cmd --permanent --add-port="$port/$protocol" >/dev/null 2>&1 || papa_warn "could not add the persistent firewalld rule for $port/$protocol."
      firewall-cmd --add-port="$port/$protocol" >/dev/null 2>&1 || papa_warn "could not add the runtime firewalld rule for $port/$protocol."
      ;;
    *)
      # Existing raw nftables/iptables rules are never flushed or replaced.
      return 0
      ;;
  esac
}

papa_ensure_port() {
  papa_port_conflict "$1" "$2" "$3"
  papa_open_port "$1" "$2"
}

papa_provision_cert() {
  local host="$1" dir="/etc/papa-net/tls/$1" name="papa-net-$1"
  if [ -s "$dir/fullchain.pem" ] && [ -s "$dir/privkey.pem" ]; then
    return 0
  fi
  papa_ensure_port 80 tcp papa-net-agent.service
  certbot certonly --standalone -n --agree-tos --register-unsafely-without-email \
    --preferred-challenges http-01 --cert-name "$name" -d "$host" || {
      echo "PAPA NET: could not issue a certificate for $host. Check DNS, inbound TCP port 80 and provider firewall rules." >&2
      return 1
    }
  install -d -m 0700 "$dir"
  ln -sfn "/etc/letsencrypt/live/$name/fullchain.pem" "$dir/fullchain.pem"
  ln -sfn "/etc/letsencrypt/live/$name/privkey.pem" "$dir/privkey.pem"
  systemctl enable --now certbot.timer >/dev/null 2>&1 || papa_warn "could not enable certbot.timer. Check certificate renewal manually."
}

papa_finish_summary() {
  case "${PAPA_FIREWALL:-none}" in
    ufw) echo "Local firewall: UFW is active. Required port rules were added for PAPA NET." ;;
    firewalld) echo "Local firewall: firewalld is active. Required port rules were added for PAPA NET." ;;
    iptables|nftables)
      echo "Local firewall: existing ${PAPA_FIREWALL} rules were detected. PAPA NET did not flush or replace them. Add inbound allow rules for: ${REQUIRED_PORTS:-none} using your persistent firewall configuration (for example netfilter-persistent on Oracle Cloud images)."
      ;;
    *) echo "Local firewall: no active UFW or firewalld was detected. PAPA NET did not install or enable a firewall. Add rules for: ${REQUIRED_PORTS:-none} if you use another local firewall." ;;
  esac
  echo "External firewall: cloud provider firewalls (Oracle VCN security lists, AWS security groups, Google Cloud VPC firewall rules, Azure NSGs and other provider panels) must independently allow inbound TCP/UDP for: ${REQUIRED_PORTS:-none}. PAPA NET cannot change provider rules."
  echo "External UDP reachability is not verified by this installer. If UDP is blocked by the provider or external firewall, Hysteria2 and WireGuard will not accept clients."
}

papa_port_preflight() {
  papa_preflight_port 7865 tcp papa-net-xray.service
  papa_preflight_port 2 tcp papa-net-xray.service
  papa_preflight_port 36963 tcp papa-net-xray.service
}
  papa_note "Checking host compatibility and installer prerequisites."
  cd /
  papa_detect_os
  papa_detect_arch
  papa_verify_expected "${EXPECTED_OS:-debian:12}" "${EXPECTED_ARCH:-auto}"
  papa_check_systemd
  papa_check_resources
  exec 9>/run/lock/papa-net-install.lock || papa_fail "cannot open the installer lock file."
  flock -n 9 || papa_fail "another PAPA NET installation is running."
  if [ -f /etc/papa-net/credentials.json ] || [ -f /usr/local/lib/papa-net/agent.py ]; then
    papa_note "existing PAPA NET installation detected; components will be refreshed and existing enrollment reused when compatible."
  fi
  export DEBIAN_FRONTEND=noninteractive
  papa_apt_update
  papa_install_packages "${PAPA_PACKAGES[@]}"
  papa_note "Preparing installation directories and checking the host environment."
  cd /
  install -d -m 0700 /etc/papa-net /var/lib/papa-net
  install -d -m 0755 /usr/local/lib/papa-net
  WORK=$(mktemp -d)
  trap 'rm -rf -- "$WORK"' EXIT
  papa_report_environment
  papa_port_preflight

  fetch_release() {
    local repo="$1" artifact="$2" digest url
    curl -fsSL --retry 3 --max-time 60 "https://api.github.com/repos/$repo/releases/latest" >"$WORK/release.json"
    read -r digest url < <(python3 - "$artifact" "$WORK/release.json" <<'PY'
import json
import re
import sys
asset, metadata = sys.argv[1:]
with open(metadata) as f:
    release = json.load(f)
entry = next(a for a in release["assets"] if a["name"] == asset)
digest = entry.get("digest") or ""
url = entry["browser_download_url"]
if not re.fullmatch(r"sha256:[a-f0-9]{64}", digest) or not url.startswith("https://github.com/"):
    raise SystemExit("Release does not publish a supported digest or asset URL")
print(digest.split(":")[1], url)
PY
    )
    curl -fsSL --retry 3 --max-time 300 "$url" -o "$WORK/$artifact"
    printf '%s  %s\n' "$digest" "$WORK/$artifact" | sha256sum --check --status
  }

  if [ "${NEED_XRAY:-1}" = 1 ] && [ ! -x /usr/local/lib/papa-net/xray ]; then
    papa_note "Downloading and verifying Xray."
    fetch_release XTLS/Xray-core "$XRAY_ASSET"
    unzip -q "$WORK/$XRAY_ASSET" xray -d "$WORK"
    install -m 0755 "$WORK/xray" /usr/local/lib/papa-net/xray
  fi
  if [ "${NEED_HY:-0}" = 1 ] && [ ! -x /usr/local/lib/papa-net/hysteria ]; then
    papa_note "Downloading and verifying Hysteria2."
    fetch_release apernet/hysteria "$HY_ASSET"
    install -m 0755 "$WORK/$HY_ASSET" /usr/local/lib/papa-net/hysteria
  fi

  if [ "${NEED_CERTBOT:-0}" = 1 ]; then
    install -d -m 0755 /etc/letsencrypt/renewal-hooks/deploy
    cat >/etc/letsencrypt/renewal-hooks/deploy/papa-net <<'PAPA_HOOK'
#!/bin/sh
case "$RENEWED_LINEAGE" in
  /etc/letsencrypt/live/papa-net-*)
    # A stopped agent is left stopped. Its next start loads the renewed files.
    systemctl kill --kill-whom=main --signal=USR1 papa-net-agent.service
    ;;
esac
PAPA_HOOK
    chmod 0755 /etc/letsencrypt/renewal-hooks/deploy/papa-net
  fi

  papa_note "Preparing ports and certificates for selected protocols."
  papa_ensure_port 7865 tcp papa-net-xray.service
  papa_ensure_port 2 tcp papa-net-xray.service
  papa_ensure_port 36963 tcp papa-net-xray.service
  papa_note "Installing agent files and systemd units."
  # Bundled agent source
  cat >"$WORK/performance.py" <<'PAPA_NET_PERFORMANCE'
"""Per-server Linux settings. No network writes until a deployment revision exists."""
import json
import os
import re
import shutil
import subprocess
from pathlib import Path
import state

DATA=Path('/var/lib/papa-net/performance.json')
TABLE='papa_net_mss'
KEYS={'cc':'net.ipv4.tcp_congestion_control','tcpRx':'net.ipv4.tcp_rmem',
      'tcpTx':'net.ipv4.tcp_wmem','udpRx':'net.ipv4.udp_rmem_min','udpTx':'net.ipv4.udp_wmem_min'}
LIMITS={'mtu':(1280,1500),'mss':(1000,1440),'tcpRx':(65536,67108864),
        'tcpTx':(65536,67108864),'udpRx':(4096,1048576),'udpTx':(4096,1048576)}

def run(*args, data=None):
    return subprocess.run(args, input=data, capture_output=True, check=True,
                          text=True, timeout=8).stdout.strip()

def module(name):
    if Path('/sys/module',name).exists():
        return True
    rel=os.uname().release
    for path in (f'/lib/modules/{rel}/modules.builtin', f'/lib/modules/{rel}/modules.builtin.modinfo'):
        try:
            if name in Path(path).read_text():
                return True
        except OSError:
            pass
    try:
        run('modinfo',name)
        return True
    except (OSError,subprocess.SubprocessError):
        return False

def sysval(key):
    return Path('/proc/sys',KEYS[key].replace('.','/')).read_text().split()

def writevalue(key,value):
    try:
        run('sysctl','-q','-w',KEYS[key]+'='+value)
    except (OSError,subprocess.SubprocessError):
        Path('/proc/sys',KEYS[key].replace('.','/')).write_text(value+chr(10))

def read_mss():
    if not shutil.which('nft'):
        return None
    if 'table inet '+TABLE not in run('nft','list','tables').splitlines():
        return None
    rule=run('nft','list','table','inet',TABLE)
    match=re.search(r'maxseg size set (\d+)',rule)
    if not match or 'papa-net-managed' not in rule:
        raise ValueError('Unmanaged MSS table')
    return int(match[1])

def inspect():
    routes=json.loads(run('ip','-j','-4','route','show','default'))
    dev=min(routes,key=lambda r:r.get('metric',0))['dev']
    if not re.fullmatch(r'[A-Za-z0-9_][A-Za-z0-9_.-]{0,14}',dev):
        raise ValueError('Unsupported uplink')
    qdiscs=json.loads(run('tc','-j','qdisc','show','dev',dev))
    root=next((q['kind'] for q in qdiscs if q.get('root')), 'unknown')
    available=Path('/proc/sys/net/ipv4/tcp_available_congestion_control').read_text().split()
    cc=[c for c in ('cubic','reno','bbr') if c in available or module('tcp_'+c)]
    queues=[q for q in ('fq','fq_codel') if q==root or module('sch_'+q)] if root in ('fq','fq_codel') else []
    actual={k:(sysval(k)[0] if k=='cc' else int(sysval(k)[-1])) for k in KEYS}
    actual.update(queue=root,mtu=int(Path('/sys/class/net',dev,'mtu').read_text()),mss=read_mss())
    return {'device':dev,'kernel':os.uname().release,'actual':actual,
            'capabilities':{'cc':cc,'queue':queues,'mss':bool(shutil.which('nft')),
                            'wireguard':module('wireguard')}}

def validate(policy,report):
    plan={k:v for k,v in policy.items() if k!='preset'}
    for k,v in plan.items():
        if k in ('cc','queue'):
            if v not in report['capabilities'][k] or v not in (('cubic','reno','bbr') if k=='cc' else ('fq','fq_codel')):
                raise ValueError('Unsupported '+k)
        elif k not in LIMITS or type(v)!=int or not LIMITS[k][0]<=v<=LIMITS[k][1]:
            raise ValueError('Invalid network parameter')
        elif k=='mss' and (not report['capabilities']['mss'] or v>plan.get('mtu',report['actual']['mtu'])-60):
            raise ValueError('Unsupported MSS')
        elif k in ('tcpRx','tcpTx') and v<int(sysval(k)[1]):
            raise ValueError('TCP maximum below system default')
    return plan

def change(dev,k,v):
    if k=='queue':
        run('tc','qdisc','replace','dev',dev,'root',v)
    elif k=='mtu':
        run('ip','link','set','dev',dev,'mtu',str(v))
    elif k=='mss':
        rules=('delete table inet '+TABLE+'\n') if read_mss()!=None else ''
        if v:
            rules+=f'''table inet {TABLE} {{
 chain output {{
  type filter hook output priority mangle; policy accept;
  oifname "{dev}" tcp flags & syn == syn tcp option maxseg size > {v} tcp option maxseg size set {v} comment "papa-net-managed"
 }}
}}
'''
        if rules:
            run('nft','-c','-f','-', data=rules)
            run('nft','-f','-', data=rules)
    else:
        if k=='cc' and v not in Path('/proc/sys/net/ipv4/tcp_available_congestion_control').read_text().split():
            run('modprobe','tcp_'+v)
        value=' '.join(sysval(k)[:2]+[str(v)]) if k in ('tcpRx','tcpTx') else str(v)
        writevalue(k,value)

def deploy(local,revision,policy,report):
    before=report['actual']
    dev=report['device']
    if local.get('device',dev)!=dev and local.get('baseline'):
        raise ValueError('Uplink changed')
    plan=validate(policy,report)
    baseline=dict(local.get('baseline',{}))
    for k in plan:
        baseline.setdefault(k,before[k])
    target={**baseline,**plan}
    changes={k:before[k] for k,v in target.items() if before[k]!=v}
    if changes:
        state.save(DATA,{**local,'undo':changes,'device':dev})
        try:
            for k in changes:
                change(dev,k,target[k])
            actual=inspect()['actual']
            if any(actual[k]!=v for k,v in target.items()):
                raise ValueError('Verification failed')
        except Exception:
            restore(dev,changes)
            raise
    new={**local,'device':dev,'revision':revision,'policy':policy,'baseline':{k:baseline[k] for k in plan},'status':'applied'}
    new.pop('failed',None)
    try:
        state.save(DATA,new)
    except OSError:
        if changes:
            restore(dev,changes)
        raise
    local.clear()
    local.update(new)

def restore(dev,undo):
    now=inspect()['actual']
    for k,v in reversed(list(undo.items())):
        if now[k]!=v:
            change(dev,k,v)
    actual=inspect()['actual']
    if any(actual[k]!=v for k,v in undo.items()):
        raise RuntimeError('Rollback incomplete')

def main():
    from agent import post
    creds=state.load('/etc/papa-net/credentials.json')
    identity={k:creds[k] for k in ('id','generation')}
    boot=Path('/proc/sys/kernel/random/boot_id').read_text().strip()
    local=state.load(DATA) if DATA.exists() else {}
    if local.get('identity')!=identity:
        local={'identity':identity,'boot':boot}
    report=inspect()
    def apply(rev,policy):
        try:
            deploy(local,rev,policy,report)
        except (ValueError,OSError,subprocess.SubprocessError):
            local.update(failed=rev,status='unsupported or failed · previous values retained')
            state.save(DATA,local)
        report.update(inspect())
    if local['boot']!=boot:
        old=local
        local={'identity':identity,'boot':boot}
        if old.get('revision') and old.get('baseline'):
            apply(old['revision'],old['policy'])
    elif local.get('undo'):
        restore(local['device'],local.pop('undo'))
        state.save(DATA,local)
        report.update(inspect())
    def sync():
        report.update(status=local.get('status','system'),revision=local.get('revision',0))
        return post(creds['origin'],'/agent/performance',{**identity,'key':creds['key'],'report':report})
    desired=sync()
    rev=desired['revision']
    if rev>max(local.get('revision',0),local.get('failed',0)):
        apply(rev,desired['policy'])
        sync()

if __name__=='__main__':
    main()

PAPA_NET_PERFORMANCE
  install -m 0644 "$WORK/performance.py" /usr/local/lib/papa-net/
  cat >"$WORK/agent.py" <<'PAPA_AGENT_SOURCE'
"""PAPA NET VPS control and accounting agent."""
import copy
import json
import os
import random
import re
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

import state

AGENT_VERSION = '1.5.0'
OPTIMIZER_CAPABILITY = 5
ROOT = Path('/etc/papa-net')
DATA = Path('/var/lib/papa-net/state.json')
renew_requested = False
SERVICES = {'xray': 'papa-net-xray.service', 'hy': 'papa-net-hysteria.service'}
OPTIMIZER = Path(__file__).with_name('optimizer.py')
DNS_OPTIMIZER = Path(__file__).with_name('optimizer_dns.py')
OPT_JOB = DATA.with_name('optimizer-job.json')
OPT_RESULT = DATA.with_name('optimizer-result.json')
DEPLOY_HELPER = Path(__file__).with_name('deployment.py')
DEPLOY_JOB = DATA.with_name('deployment-job.json')
DEPLOY_RESULT = DATA.with_name('deployment-result.json')
deployment_child = None
optimizer_child = None
optimizer_deadline = 0
optimizer_pending = False
optimizer_capability = None


def deployment_reply(job, credentials):
    global deployment_child
    if not job or job.get('generation') != credentials['generation']:
        return
    job_id = job.get('id')
    if not isinstance(job_id, str) or not re.fullmatch(r'[0-9a-f-]{36}', job_id):
        return
    if deployment_child is not None and deployment_child.poll() is None:
        return
    if state.load(DEPLOY_JOB).get('id') == job_id:
        if state.load(DEPLOY_RESULT).get('id') != job_id:
            state.save(DEPLOY_RESULT, {'id': job_id, 'status': 'failed',
                                       'error': 'Preparation was interrupted. Cancel and submit the deployment again.'})
        return
    state.save(DEPLOY_JOB, job)
    deployment_child = subprocess.Popen(
        [sys.executable, str(DEPLOY_HELPER), str(DEPLOY_JOB), str(DEPLOY_RESULT)],
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )


def interrupt_optimizer(job_id, reason):
    import optimizer_dns
    result = state.load(OPT_RESULT)
    if result.get('id') != job_id:
        result = {'id': job_id}
    record = optimizer_dns.journal()
    if record.get('id') == job_id:
        if record.get('phase') == 'committed':
            result['status'] = 'applied'
        else:
            try:
                restored = optimizer_dns.recover(job_id)
            except (OSError, ValueError):
                restored = False
            result['status'] = 'rolled_back' if restored else 'manual_recovery'
    else:
        result['status'] = 'cancelled' if reason == 1 else 'failed'
    result['errorCode'] = reason
    state.save(OPT_RESULT, result)


def optimizer_tick(credentials):
    global optimizer_child, optimizer_deadline
    if optimizer_child is None and not optimizer_pending:
        return False, {}
    # Poll before reading the atomic result so an exit cannot invalidate a running snapshot.
    exited = optimizer_child is not None and optimizer_child.poll() is not None
    if exited:
        if optimizer_child.returncode:
            # A signal or resource limit may have killed the worker before its probes.
            try:
                os.killpg(optimizer_child.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        optimizer_child = None
        optimizer_deadline = 0
    result = state.load(OPT_RESULT)
    if optimizer_child is not None:
        if time.monotonic() < min(optimizer_deadline, result.get('localDeadline', optimizer_deadline)):
            return True, result
        optimizer_reply({'id': state.load(OPT_JOB)['id'], 'cancelled': True, 'errorCode': 2}, credentials)
    elif result.get('status') == 'running' or (exited and optimizer_pending and not result.get('id')):
        interrupt_optimizer(state.load(OPT_JOB)['id'], 3)
    elif result.get('status') == 'trial' and state.load(OPT_JOB).get('kind') == 'cycle':
        import optimizer_dns
        if optimizer_dns.journal().get('phase') != 'trial':
            interrupt_optimizer(result['id'], 3)
    return False, result


def optimizer_reply(reply, credentials):
    global optimizer_child, optimizer_deadline, optimizer_pending
    if not reply or not (reply.get('acknowledged') or reply.get('cancelled') or 'generation' in reply):
        return
    job_id = reply.get('id', '')
    if not isinstance(job_id, str) or not re.fullmatch(r'[0-9a-f-]{36}', job_id):
        return
    if reply.get('acknowledged'):
        if optimizer_pending and state.load(OPT_RESULT).get('id') == job_id:
            OPT_RESULT.unlink(missing_ok=True)
            optimizer_pending = False
        return
    previous = state.load(OPT_JOB)
    if reply.get('cancelled'):
        result = state.load(OPT_RESULT)
        if result.get('id') == job_id and result.get('status') in ('applied', 'rolled_back', 'manual_recovery'):
            return
        if previous.get('id') != job_id and (optimizer_child is not None or result.get('status') == 'trial'):
            return
        optimizer_pending = True
        if optimizer_child is not None:
            try:
                os.killpg(optimizer_child.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            optimizer_child.wait()
            optimizer_child = None
            optimizer_deadline = 0
        if previous.get('kind') == 'cycle' and previous.get('id') == job_id:
            interrupt_optimizer(job_id, reply.get('errorCode', 1))
            return
        if DNS_OPTIMIZER.is_file() and previous.get('id') == job_id:
            import optimizer_dns
            optimizer_dns.recover(job_id)
        state.save(OPT_RESULT, {'id': job_id, 'status': 'cancelled'})
        return
    kind = reply.get('kind')
    if reply.get('generation') != credentials['generation'] or reply.get('expires', 0) <= time.time() * 1000:
        return
    if reply.get('commit') and DNS_OPTIMIZER.is_file() and previous.get('id') == job_id:
        import optimizer_dns
        result = state.load(OPT_RESULT)
        if result.get('id') == job_id and result.get('status') == 'trial':
            healthy = kind != 'cycle' or optimizer_dns.health(credentials['origin'])
            committed = healthy and optimizer_dns.commit(job_id)
            result['status'] = 'applied' if committed else (
                'rolled_back' if optimizer_dns.recover(job_id) else 'manual_recovery')
            state.save(OPT_RESULT, result)
        return
    if not OPTIMIZER.is_file() or kind not in ('observe', 'advanced', 'transfer', 'dns-optimize', 'dns-rollback', 'cycle'):
        return
    if kind == 'cycle' and (reply.get('approved') is not True or
                            (deployment_child is not None and deployment_child.poll() is None)):
        return
    dns_job = kind.startswith('dns-') or kind == 'cycle'
    minimum = 120000 if dns_job else 85000
    if reply.get('expires', 0) <= time.time() * 1000 + minimum:
        return
    if dns_job and (not DNS_OPTIMIZER.is_file() or reply.get('candidate') != 1):
        return
    if optimizer_child is not None:
        return
    optimizer_pending = True
    if previous.get('id') == job_id:
        if not OPT_RESULT.exists():
            state.save(OPT_RESULT, {'id': job_id, 'status': 'failed'})
        return
    OPT_RESULT.unlink(missing_ok=True)
    state.save(OPT_JOB, {'id': job_id, 'kind': kind})
    extra = [credentials['origin'], str(reply.get('target', ''))] if dns_job else []
    if kind == 'cycle' and reply.get('cdn'):
        extra.append(json.dumps(reply['cdn'], separators=(',', ':')))
    try:
        optimizer_child = subprocess.Popen([sys.executable, str(OPTIMIZER), kind, job_id, str(OPT_RESULT), *extra],
                                           stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                           stderr=subprocess.DEVNULL, start_new_session=True)
    except OSError:
        state.save(OPT_RESULT, {'id': job_id, 'status': 'failed'})
        return
    optimizer_deadline = time.monotonic() + (145 if dns_job else 100)
    if kind == 'cycle':
        optimizer_deadline = time.monotonic() + min(360, reply['expires'] / 1000 - time.time())


def request(url, body=None, headers=None, timeout=15):
    headers = dict(headers or {})
    headers.setdefault('User-Agent', 'PAPA-NET-Agent/' + AGENT_VERSION)
    data = None
    if body is not None:
        data = json.dumps(body, separators=(',', ':')).encode()
        headers['Content-Type'] = 'application/json'
    req = urllib.request.Request(url, data=data, headers=headers)
    with urllib.request.urlopen(req, timeout=timeout) as response:
        return json.load(response)


def post(origin, path, body):
    return request(origin.rstrip('/') + path, body)


def run(*args, check=True):
    return subprocess.run(args, check=check, text=True, capture_output=True, timeout=15)


def read_xray():
    reply = json.loads(run('/usr/local/lib/papa-net/xray', 'api', 'statsquery',
                           '--server=127.0.0.1:10085').stdout)
    counters = {}
    for stat in reply.get('stat', []):
        fields = stat['name'].split('>>>')
        if len(fields) == 4 and fields[0] == 'user' and fields[2] == 'traffic':
            direction = {'uplink': 0, 'downlink': 1}.get(fields[3])
            if direction is not None:
                counters.setdefault(fields[1], [0, 0])[direction] = int(stat.get('value', 0))
    return counters


def read_hy(config):
    stats = request('http://127.0.0.1:10086/traffic', headers={
        'Authorization': config['trafficStats']['secret'],
    }, timeout=3)
    # Hysteria reports TCP/UDP bytes sent and received by the server.
    return {user: [int(pair.get('rx', 0)), int(pair.get('tx', 0))]
            for user, pair in stats.items()}


def account(current, source, epoch, counters):
    snapshots = current.setdefault('snapshots', {})
    previous = snapshots.get(source, {})
    old = previous.get('counters', {}) if previous.get('epoch') == epoch else {}
    for user, pair in counters.items():
        total = current['usage'].setdefault(user, [0, 0])
        for i, count in enumerate(pair):
            prior = old.get(user, [0, 0])[i]
            total[i] += count - prior if count >= prior else count
    snapshots[source] = {'epoch': epoch, 'counters': {**old, **counters}}


def collect(current):
    health = {}
    for source, service in SERVICES.items():
        if not (ROOT / f'{source}.json').exists():
            continue
        try:
            epoch = run('systemctl', 'show', '-p', 'InvocationID', '--value', service).stdout.strip()
            if not epoch:
                raise ValueError('missing service invocation')
            config = state.load(ROOT / f'{source}.json')
            counters = read_xray() if source == 'xray' else read_hy(config)
            after = run('systemctl', 'show', '-p', 'InvocationID', '--value', service).stdout.strip()
            if after == epoch:
                account(current, source, epoch, counters)
            health[source] = after == epoch
        except (OSError, ValueError, subprocess.SubprocessError) as exc:
            health[source] = False
            print(f'{source} statistics unavailable: {type(exc).__name__}', flush=True)
    wg_path = ROOT / 'wg.json'
    if wg_path.exists():
        import wireguard
        try:
            epoch, counters = wireguard.counters(state.load(wg_path))
            account(current, 'wg', epoch, counters)
            health['wg'] = True
        except (OSError, ValueError, subprocess.SubprocessError) as exc:
            health['wg'] = False
            print(f'WireGuard statistics unavailable: {type(exc).__name__}', flush=True)
    return {'services': health, 'load1': os.getloadavg()[0], 'agent': AGENT_VERSION}


def sync_once(origin, server_id, key, path, metrics=None):
    current = state.load(path)
    if 'pending' not in current:
        if os.name == 'posix':
            from metrics import system_metrics
            metrics = {**(metrics or {}), **system_metrics()}
        current['pending'] = {'id': server_id, 'key': key, 'seq': current['seq'] + 1,
                              'usage': current['usage'], 'metrics': metrics or {},
                              'version': current.get('version', 0)}
        if optimizer_capability and metrics is not None:
            current['pending']['metrics']['optimizer'] = optimizer_capability
            if optimizer_pending:
                result = state.load(OPT_RESULT)
                result.pop('localDeadline', None)
                if result.get('id'):
                    current['pending']['optimizer'] = result
        if DEPLOY_HELPER.is_file() and DEPLOY_HELPER.with_name('prepare-deployment.sh').is_file():
            current['pending']['metrics']['deployment'] = 1
            if DEPLOY_RESULT.exists():
                current['pending']['deploymentPreparation'] = state.load(DEPLOY_RESULT)
            if current.get('deployment_failure'):
                current['pending']['deploymentFailure'] = current['deployment_failure']
        state.save(path, current)
    reply = post(origin, '/agent/sync', current['pending'])
    if reply.get('seq') != current['pending']['seq']:
        raise ValueError('invalid acknowledgement')
    current['seq'] = reply['seq']
    current['baseline'] = current['pending']['usage']
    if 'limits' in reply:
        current['limits'] = reply['limits']
    if 'config' in reply:
        current['desired'] = reply['config']
        current['desired_version'] = reply['version']
        if reply.get('deploymentApply'):
            if current.get('deployment_apply') != reply['deploymentApply']:
                current.pop('deployment_failure', None)
            current['deployment_apply'] = reply['deploymentApply']
        else:
            current.pop('deployment_apply', None)
            current.pop('deployment_failure', None)
    elif current.get('version') == reply.get('version') and not reply.get('deploymentApply'):
        current.pop('deployment_apply', None)
        current.pop('deployment_failure', None)
    del current['pending']
    state.save(path, current)
    return reply


def permitted_config(current):
    denied = set()
    now = time.time() * 1000
    for user, limit in current.get('limits', {}).items():
        consumed = sum(current['usage'].get(user, [0, 0])) - sum(current['baseline'].get(user, [0, 0]))
        if ((limit['expires'] is not None and limit['expires'] <= now) or
                (limit['remaining'] is not None and consumed >= limit['remaining'])):
            denied.add(user)
    config = copy.deepcopy(current['desired'])
    if config.get('xray'):
        for inbound in config['xray'].get('inbounds', []):
            settings = inbound.get('settings', {})
            if 'clients' in settings:
                settings['clients'] = [user for user in settings['clients'] if user.get('email') not in denied]
        config['xray']['inbounds'] = [
            inbound for inbound in config['xray']['inbounds']
            if inbound['protocol'] != 'shadowsocks' or inbound['settings']['clients']
        ]
        if len(config['xray']['inbounds']) == 1:
            config['xray'] = None
    if config.get('hy'):
        auth = config['hy']['auth']['userpass']
        config['hy']['auth']['userpass'] = {user: password for user, password in auth.items() if user not in denied}
        # Hysteria's userpass loader requires a nonempty credential map.
        if not config['hy']['auth']['userpass']:
            config['hy'] = None
    if config.get('wg'):
        config['wg']['peers'] = [p for p in config['wg']['peers'] if p['id'] not in denied]
    return config


def apply_wireguard(current, desired):
    path = ROOT / 'wg.json'
    if not desired and not path.exists():
        return
    import wireguard
    previous = state.load(path) if path.exists() else None
    if previous == desired and wireguard.exists():
        return
    if previous != desired:
        collect(current)
        state.save(DATA, current)
    try:
        wireguard.apply(desired, previous)
    except Exception:
        if previous:
            wireguard.teardown()
        path.unlink(missing_ok=True)
        raise
    old_ids = {p['id']: p['publicKey'] for p in (previous or {}).get('peers', [])}
    new_ids = {p['id']: p['publicKey'] for p in (desired or {}).get('peers', [])}
    checkpoint = current.get('snapshots', {}).get('wg', {}).get('counters', {})
    for user in old_ids:
        if new_ids.get(user) != old_ids[user]:
            checkpoint.pop(user, None)
    if desired:
        state.save(path, desired)
    else:
        path.unlink(missing_ok=True)
    return True


def apply(current, renew=False):
    if 'desired' not in current:
        return
    if renew:
        collect(current)
        state.save(DATA, current)
    config = permitted_config(current)
    failure = None
    for source, service in SERVICES.items():
        path = ROOT / f'{source}.json'
        desired = config[source]
        old = state.load(path) if path.exists() else None
        candidate = ROOT / f'{source}.candidate.json'
        phase = 'checking service state'
        try:
            if desired == old:
                if desired and renew:
                    run('systemctl', 'restart', service)
                elif desired and run('systemctl', 'is-active', '--quiet', service, check=False).returncode:
                    run('systemctl', 'start', service)
                elif desired is None and not run('systemctl', 'is-active', '--quiet', service, check=False).returncode:
                    run('systemctl', 'stop', service)
                continue
            collect(current)
            state.save(DATA, current)
            if desired is None:
                phase = 'stopping disabled service'
                run('systemctl', 'stop', service)
                path.unlink(missing_ok=True)
            else:
                phase = 'writing candidate configuration'
                state.save(candidate, desired)
                if source == 'xray':
                    phase = 'validating candidate configuration'
                    run('/usr/local/lib/papa-net/xray', 'run', '-test', '-config', str(candidate))
                os.replace(candidate, path)
                phase = 'restarting service with the approved configuration'
                run('systemctl', 'restart', service)
                time.sleep(1)
                phase = 'checking service startup'
                run('systemctl', 'is-active', '--quiet', service)
        except Exception as exc:
            failure = failure or (service, phase, exc)
            if desired != old:
                # Fail closed even if validation fails before replacing the config.
                try:
                    run('systemctl', 'stop', service)
                except (OSError, subprocess.SubprocessError) as stop_exc:
                    print(f'{source} stop failed: {type(stop_exc).__name__}', flush=True)
                path.unlink(missing_ok=True)
                candidate.unlink(missing_ok=True)
    try:
        wg_changed = apply_wireguard(current, config.get('wg'))
    except Exception as exc:
        failure = failure or ('WireGuard', 'applying interface configuration', exc)
    if failure:
        service, phase, exc = failure
        if current.get('deployment_apply'):
            reason = f'exit code {exc.returncode}' if isinstance(exc, subprocess.CalledProcessError) else type(exc).__name__
            current['deployment_failure'] = {
                'id': current['deployment_apply'],
                'error': f'{service}: failed while {phase} ({reason}). '
                         f'Inspect the VPS journal for {service} and verify the listener ports, files and service dependencies.',
            }
            state.save(DATA, current)
        raise exc
    if wg_changed or current.get('version') != current['desired_version'] or 'deployment_failure' in current:
        current['version'] = current['desired_version']
        current.pop('deployment_failure', None)
        state.save(DATA, current)


def enroll(metadata):
    credentials = ROOT / 'credentials.json'
    if credentials.exists():
        saved = state.load(credentials)
        if saved['origin'] != metadata['origin'] or saved['id'] != metadata['id']:
            raise ValueError('this VPS already belongs to a different enrollment')
        if saved['generation'] == metadata['generation']:
            return
        if saved['generation'] > metadata['generation']:
            raise ValueError('stale enrollment')
    reply = post(metadata['origin'], '/agent/enroll', {'id': metadata['id'], 'token': metadata['token']})
    for unit in ['papa-net-agent.service', *SERVICES.values()]:
        run('systemctl', 'stop', unit)
    if (ROOT / 'wg.json').exists():
        import wireguard
        wireguard.teardown()
        (ROOT / 'wg.json').unlink()
    state.save(DATA, {'seq': 0, 'usage': {}})
    state.save(credentials, {k: metadata[k] for k in ('origin', 'id', 'generation')} | {'key': reply['key']})


def request_renewal(_signal, _frame):
    global renew_requested
    renew_requested = True


def revoke(current):
    current.update(desired={'xray': None, 'hy': None}, desired_version=0, version=0)
    state.save(DATA, current)
    apply(current)


def main():
    global renew_requested, optimizer_pending, optimizer_capability
    if len(sys.argv) > 1 and sys.argv[1] == 'report-upgrade':
        credentials = state.load(ROOT / 'credentials.json')
        body = {k: credentials[k] for k in ('id', 'key', 'generation')}
        request(credentials['origin'].rstrip('/') + '/agent/optimizer-staged',
                dict(body, agent=AGENT_VERSION, optimizer=OPTIMIZER_CAPABILITY), timeout=5)
        return
    if len(sys.argv) > 1 and sys.argv[1] == 'enroll':
        enroll(json.load(sys.stdin))
        return
    signal.signal(signal.SIGUSR1, request_renewal)
    credentials = state.load(ROOT / 'credentials.json')
    optimizer_pending = OPT_RESULT.exists()
    if OPTIMIZER.is_file():
        optimizer_capability = OPTIMIZER_CAPABILITY if DNS_OPTIMIZER.is_file() else 1
    if DNS_OPTIMIZER.is_file() and (DATA.parent / 'optimizer-dns/transaction.json').is_file():
        import optimizer_dns
        try:
            optimizer_dns.recover()
        except (OSError, ValueError):
            print('optimizer crash recovery requires inspection', flush=True)
    delay, next_sync, retry_apply = 1, 0, 0
    failed_config = None
    while True:
        import fcntl
        with open('/run/lock/papa-net-maintenance.lock','a') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            running, result = optimizer_tick(credentials)
            current = state.load(DATA)
            metrics = collect(current)
            state.save(DATA, current)
            syncing = time.monotonic() >= next_sync
            if syncing:
                try:
                    reply = sync_once(credentials['origin'], credentials['id'], credentials['key'], DATA, metrics)
                    if 'config' in reply and (running or result.get('status') == 'trial'):
                        optimizer_reply({'id': state.load(OPT_JOB).get('id'), 'cancelled': True, 'errorCode': 4}, credentials)
                    instruction = reply.get('optimizer') or {}
                    if 'config' not in reply or instruction.get('cancelled') or instruction.get('acknowledged'):
                        optimizer_reply(instruction, credentials)
                    if reply.get('deploymentPreparation') and (optimizer_child is None or optimizer_child.poll() is not None):
                        deployment_reply(reply['deploymentPreparation'], credentials)
                    active_cycle = optimizer_pending and instruction.get('kind') == 'cycle'
                    next_sync = time.monotonic() + (6 if active_cycle else 60 + random.random() * 3)
                    delay = 1
                except Exception as exc:
                    if running or result.get('status') == 'trial':
                        optimizer_reply({'id': state.load(OPT_JOB).get('id'), 'cancelled': True, 'errorCode': 5}, credentials)
                    if isinstance(exc, urllib.error.HTTPError) and exc.code == 401:
                        revoke(state.load(DATA))
                    print(f'sync failed: {type(exc).__name__}', flush=True)
                    next_sync = time.monotonic() + delay + random.random()
                    delay = min(delay * 2, 300)
            candidate = {}
            try:
                candidate = state.load(DATA) if syncing else current
                if (not candidate.get('deployment_failure') or time.monotonic() >= retry_apply or
                        permitted_config(candidate) != failed_config):
                    apply(candidate, renew_requested)
                    renew_requested = False
            except Exception as exc:
                print(f'configuration apply failed: {type(exc).__name__}', flush=True)
                failed_config = permitted_config(candidate) if candidate.get('deployment_failure') else None
                retry_apply = time.monotonic() + 60
        time.sleep(3)


if __name__ == '__main__':
    main()





PAPA_AGENT_SOURCE
  cat >"$WORK/state.py" <<'PAPA_STATE_SOURCE'
"""Durable state primitives for the PAPA NET agent (no network side effects on import)."""
import json
import os
import tempfile


def load(path):
    try:
        with open(path, encoding='utf-8') as f:
            return json.load(f)
    except FileNotFoundError:
        return {'seq': 0, 'usage': {}}


def save(path, state):
    directory = os.path.dirname(path) or '.'
    os.makedirs(directory, mode=0o700, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=directory, prefix='.state-')
    try:
        if hasattr(os, 'fchmod'):
            os.fchmod(fd, 0o600)
        with os.fdopen(fd, 'w', encoding='utf-8') as f:
            json.dump(state, f, separators=(',', ':'))
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
        if os.name == 'posix':
            dfd = os.open(directory, os.O_RDONLY)
            try:
                os.fsync(dfd)
            finally:
                os.close(dfd)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


PAPA_STATE_SOURCE
  cat >"$WORK/metrics.py" <<'PAPA_METRICS'
import os
import platform as _platform
import shutil
import ssl
import subprocess
import time
from pathlib import Path

last_cpu = None
versions = {}
platform_cache = None

def certificate_days(cert):
    """Only advertise a staged origin when its key, hostname and dates match."""
    host = cert.parent.name
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(cert, cert.parent / 'privkey.pem', password=lambda: b'')
    lines = subprocess.check_output(
        ['openssl', 'x509', '-in', str(cert), '-noout', '-dates', '-checkhost', host],
        timeout=3, text=True, env={**os.environ, 'LC_ALL':'C'}).splitlines()
    if f'Hostname {host} does match certificate' not in lines:
        raise ValueError('origin hostname mismatch')
    dates = dict(line.split('=', 1) for line in lines if '=' in line)
    now = time.time()
    if ssl.cert_time_to_seconds(dates['notBefore']) > now:
        raise ValueError('origin not valid yet')
    return int((ssl.cert_time_to_seconds(dates['notAfter']) - now) / 86400)

def detect_firewall():
    try:
        if shutil.which('ufw'):
            status = subprocess.run(['ufw','status'],capture_output=True,text=True,timeout=3)
            if 'Status: active' in status.stdout:
                return 'ufw'
        if shutil.which('firewall-cmd') and subprocess.run(['firewall-cmd','--state'],capture_output=True,timeout=3).returncode == 0:
            return 'firewalld'
        if shutil.which('iptables-save'):
            saved = subprocess.run(['iptables-save'],capture_output=True,text=True,timeout=3)
            if saved.returncode == 0 and any(line.startswith('-A ') for line in saved.stdout.splitlines()):
                return 'iptables'
        if shutil.which('nft'):
            rules = subprocess.run(['nft','list','ruleset'],capture_output=True,text=True,timeout=3)
            if rules.returncode == 0 and 'table ' in rules.stdout:
                return 'nftables'
    except (OSError,subprocess.SubprocessError):
        pass
    return 'none'

def platform_info():
    info = {'arch': _platform.machine(), 'kernel': _platform.release(),
            'systemd': Path('/run/systemd/system').is_dir()}
    try:
        data = {}
        for line in Path('/etc/os-release').read_text().splitlines():
            if '=' in line:
                key, value = line.split('=',1)
                data[key] = value.strip().strip('"')
        os_id, version = data.get('ID','unknown'), data.get('VERSION_ID','')
        info['os'] = os_id + (':' + version if version else '')
        info['name'] = data.get('PRETTY_NAME', info['os'])[:80]
    except OSError:
        info['os'] = 'unknown'
    try:
        virt = subprocess.check_output(['systemd-detect-virt'],text=True,timeout=3).strip()
        info['virt'] = virt or 'none'
    except (OSError,subprocess.SubprocessError):
        info['virt'] = 'unknown'
    info['firewall'] = detect_firewall()
    return info

def system_metrics():
    global last_cpu, platform_cache
    result = {}
    if platform_cache is None:
        platform_cache = platform_info()
    try:
        ticks = list(map(int, Path('/proc/stat').read_text().splitlines()[0].split()[1:9]))
        sample = (sum(ticks), ticks[3] + ticks[4])
        if last_cpu and sample[0] > last_cpu[0]:
            result['cpu'] = round(100 * (1 - (sample[1]-last_cpu[1])/(sample[0]-last_cpu[0])), 1)
        last_cpu = sample
        mem = {x.split(':')[0]: int(x.split()[1]) for x in Path('/proc/meminfo').read_text().splitlines()}
        result['ram'] = round(100 * (1 - mem['MemAvailable']/mem['MemTotal']), 1)
        disk = shutil.disk_usage('/')
        result['disk'] = round(100 * disk.used / disk.total, 1)
        fields = [line.split(':')[1].split() for line in Path('/proc/net/dev').read_text().splitlines()[2:] if line.split(':')[0].strip() != 'lo']
        result['rx'] = sum(int(f[0]) for f in fields)
        result['tx'] = sum(int(f[8]) for f in fields)
        result['tcpEstablished'] = sum(line.split()[3] == '01' for name in ['tcp','tcp6'] if (p:=Path('/proc/net', name)).exists() for line in p.read_text().splitlines()[1:])
        for name in ('xray','hysteria'):
            path = Path('/usr/local/lib/papa-net',name)
            if path.exists() and name not in versions:
                versions[name] = subprocess.check_output([str(path),'version'],timeout=3,text=True).strip()[:100]
        result.update(versions)
        result['platform'] = platform_cache
        import json
        status = Path('/var/lib/papa-net/update.json')
        if status.exists():
            result['updates'] = {k:v.get('result') for k,v in json.loads(status.read_text()).items()}
        result['certDays'] = {}
        for cert in Path('/etc/papa-net/tls').glob('*/fullchain.pem'):
            try:
                result['certDays'][cert.parent.name] = certificate_days(cert)
            except (OSError,ValueError,KeyError,subprocess.SubprocessError):
                result['partial'] = True
    except (OSError,ValueError,KeyError,subprocess.SubprocessError):
        result['partial'] = True
    return result


PAPA_METRICS
  cat >"$WORK/update.py" <<'PAPA_UPDATE_SOURCE'
"""Opt-in updater for the official stable PAPA NET proxy binaries."""
import argparse
import hashlib
import json
import os
import platform
import re
import shutil
import tempfile
import time
import urllib.request
import zipfile
from pathlib import Path

import agent
import state

BIN = Path('/usr/local/lib/papa-net')
STATUS = Path('/var/lib/papa-net/update.json')
LOCK = Path('/run/lock/papa-net-maintenance.lock')
REPOS = {'xray': 'XTLS/Xray-core', 'hy': 'apernet/hysteria'}


def asset_name(source):
    arch = platform.machine()
    names = {
        'x86_64': {'xray': 'Xray-linux-64.zip', 'hy': 'hysteria-linux-amd64'},
        'aarch64': {'xray': 'Xray-linux-arm64-v8a.zip', 'hy': 'hysteria-linux-arm64'},
    }
    return names[arch][source]


def official_asset(source):
    repo = REPOS[source]
    uri = f'https://api.github.com/repos/{repo}/releases/latest'
    req = urllib.request.Request(uri, headers={'Accept': 'application/vnd.github+json'})
    with urllib.request.urlopen(req, timeout=30) as response:
        release = json.load(response)
    if release['draft'] or release['prerelease']:
        raise ValueError('release is not stable')
    item = next(item for item in release['assets'] if item['name'] == asset_name(source))
    url, digest = item['browser_download_url'], item.get('digest') or ''
    if not url.startswith(f'https://github.com/{repo}/releases/download/'):
        raise ValueError('invalid official asset URL')
    if not re.fullmatch(r'sha256:[a-f0-9]{64}', digest):
        raise ValueError('missing official SHA-256 digest')
    return url, digest[7:]


def stage(source, url, expected_digest, work):
    archive = work / 'asset'
    candidate = work / 'candidate'
    digest = hashlib.sha256()
    total = 0
    with urllib.request.urlopen(url, timeout=30) as response, archive.open('wb') as out:
        while chunk := response.read(1024 * 1024):
            total += len(chunk)
            if total > 128 * 1024 * 1024:
                raise ValueError('release artifact too large')
            digest.update(chunk)
            out.write(chunk)
    if digest.hexdigest() != expected_digest:
        raise ValueError('release artifact digest mismatch')
    if source == 'xray':
        with zipfile.ZipFile(archive) as release, candidate.open('wb') as out:
            member = release.getinfo('xray')
            if member.file_size > 256 * 1024 * 1024:
                raise ValueError('release executable too large')
            with release.open(member) as exe:
                shutil.copyfileobj(exe, out)
    else:
        archive.replace(candidate)
    candidate.chmod(0o755)
    return candidate


def file_digest(path):
    digest = hashlib.sha256()
    with path.open('rb') as binary:
        while chunk := binary.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def replace_binary(staged, destination):
    with staged.open('r+b') as binary:
        os.fsync(binary.fileno())
    staged.replace(destination)
    if os.name == 'posix':
        directory = os.open(destination.parent, os.O_RDONLY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)


def restart_healthy(source, service, config):
    agent.run('systemctl', 'restart', service)
    for _ in range(10):
        time.sleep(1)
        try:
            agent.run('systemctl', 'is-active', '--quiet', service)
            if source == 'xray':
                agent.read_xray()
            else:
                agent.read_hy(state.load(config))
            return
        except Exception:
            continue
    raise RuntimeError(f'{service} failed its health check')


def update(source, status):
    binary = BIN / ('xray' if source == 'xray' else 'hysteria')
    previous = binary.with_suffix('.previous')
    config = agent.ROOT / f'{source}.json'
    service = agent.SERVICES[source]
    record = status.setdefault(source, {})
    if record.get('result') == 'activating':
        restore = BIN / f'.{binary.name}.restore'
        shutil.copy2(previous, restore)
        replace_binary(restore, binary)
        if record['active']:
            restart_healthy(source, service, config)
        record.update(result='rolled_back', detail='recovered interrupted activation')
        return
    if not binary.is_file():
        record.update(result='skipped', detail='not installed')
        return
    url, digest = official_asset(source)
    if record.get('rejected_digest') == digest:
        record.update(result='quarantined', detail='waiting for a different release')
        return
    if record.get('installed_digest') == digest and record.get('binary_digest') == file_digest(binary):
        record.update(result='current', detail='')
        return
    with tempfile.TemporaryDirectory(prefix='.papa-update-', dir=BIN) as temp:
        work = Path(temp)
        candidate = stage(source, url, digest, work)
        candidate_digest = file_digest(candidate)
        if candidate_digest == file_digest(binary):
            record.update(result='current', detail='', installed_digest=digest, binary_digest=candidate_digest)
            return
        if source == 'xray' and config.exists():
            agent.run(str(candidate), 'run', '-test', '-config', str(config))
        active = not agent.run('systemctl', 'is-active', '--quiet', service, check=False).returncode
        backup = work / 'previous'
        shutil.copy2(binary, backup)
        replace_binary(backup, previous)
        if active and agent.DATA.exists():
            current = state.load(agent.DATA)
            if not agent.collect(current)['services'].get(source):
                raise RuntimeError('cannot checkpoint traffic before update')
            state.save(agent.DATA, current)
        record.update(result='activating', active=active, detail='', rejected_digest=digest)
        state.save(STATUS, status)
        try:
            replace_binary(candidate, binary)
            if active:
                restart_healthy(source, service, config)
        except Exception:
            restore = work / 'restore'
            shutil.copy2(previous, restore)
            replace_binary(restore, binary)
            if active:
                restart_healthy(source, service, config)
            record.update(result='rolled_back', detail='new version failed activation')
            raise
        record.update(result='updated', rejected_digest=None, detail='', installed_digest=digest, binary_digest=candidate_digest)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apply', action='store_true', required=True)
    parser.parse_args()
    import fcntl

    failed = False
    with LOCK.open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        status = state.load(STATUS) if STATUS.exists() else {}
        for source in REPOS:
            try:
                update(source, status)
            except Exception as exc:
                failed = True
                record = status.setdefault(source, {})
                if record.get('result') not in {'activating', 'rolled_back'}:
                    record.update(result='failed', detail=type(exc).__name__)
                else:
                    record['detail'] += f' ({type(exc).__name__})'
                print(f'{source} update failed: {type(exc).__name__}', flush=True)
            status[source]['checked_at'] = int(time.time())
            state.save(STATUS, status)
    return int(failed)


if __name__ == '__main__':
    raise SystemExit(main())


PAPA_UPDATE_SOURCE
  cat >"$WORK/optimizer.py" <<'PAPA_OPTIMIZER_SOURCE'
"""Bounded diagnostics and the registered, watchdog-protected DNS trial."""
import ipaddress
import json
import os
import re
import shutil
import statistics
from concurrent.futures import ThreadPoolExecutor
import subprocess
import sys
import time
from pathlib import Path

import state

ENDPOINT = "speed.cloudflare.com"
LIMITS = {"download": (524288, 8388608), "upload": (262144, 4194304)}
SERVICES = ("papa-net-agent", "papa-net-xray", "papa-net-hysteria")
SOCKET_GROUPS = {"xray": "Xray", "hysteria": "Hysteria", "systemd-resolve": "Resolver"}


def command(*args, timeout=3, data=None, allow_failure=False, limit=32768):
    try:
        with subprocess.Popen(args, stdin=subprocess.PIPE if data is not None else subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as child:
            if data is not None:
                raise ValueError("Use guarded_transfer for input")
            import select
            until = time.monotonic() + timeout
            result = bytearray()
            try:
                while len(result) <= limit:
                    remaining = until - time.monotonic()
                    if remaining <= 0 or not select.select([child.stdout], [], [], remaining)[0]:
                        return None
                    block = os.read(child.stdout.fileno(), min(4096, limit + 1 - len(result)))
                    if not block:
                        code = child.wait(timeout=max(0.01, until - time.monotonic()))
                        return bytes(result) if code == 0 or allow_failure else None
                    result.extend(block)
                return None
            finally:
                if child.poll() is None:
                    child.kill()
    except (OSError, subprocess.SubprocessError):
        return None


def counters():
    result = {}
    for path in ("/proc/net/snmp", "/proc/net/netstat"):
        try:
            rows = Path(path).read_text().splitlines()
            for names, values in zip(rows[::2], rows[1::2]):
                prefix, *keys = names.split()
                result.update({prefix[:-1] + k: int(v) for k, v in zip(keys, values.split()[1:])})
        except (OSError, ValueError):
            continue
    try:
        rows = [line.split() for line in Path("/proc/net/softnet_stat").read_text().splitlines()]
        for name, col in (("softnetDrops", 1), ("softnetSqueeze", 2)):
            result[name] = sum(int(line[col], 16) for line in rows)
    except (OSError, ValueError, IndexError):
        pass
    return result


def boot():
    return Path("/proc/sys/kernel/random/boot_id").read_text().strip()


def cpu():
    return [int(v) for v in Path("/proc/stat").read_text().splitlines()[0].split()[1:9]]


def available():
    match = re.search(r"^MemAvailable:\s+(\d+)", Path("/proc/meminfo").read_text(), re.M)
    return int(match[1]) // 1024 if match else 0


def socket_records(output, protocol):
    if output is None:
        return None
    records = {}
    for line in re.split(rb"\n(?=\S)", output):
        inode = re.search(rb"\bino:(\d+)", line)
        cookie = re.search(rb"\bsk:([\da-f]+)", line)
        value = re.search(rb"\bretrans:\d+/(\d+)", line) if protocol == "tcp" else re.search(rb",d(\d+)\)", line)
        if not inode or not cookie or int(inode[1]) == 0:
            continue
        if protocol == "udp" and not value:
            continue
        if protocol == "tcp" and b"bytes_acked:" not in line and b"segs_out:" not in line and not value:
            continue
        owners = re.findall(rb'\("([^"]+)",pid=\d+', line)
        categories = {SOCKET_GROUPS.get(name.decode(errors="replace"), "Other") for name in owners}
        owner = categories.pop() if len(categories) == 1 else "Unknown"
        records[(inode[1], cookie[1])] = (owner, int(value[1]) if value else 0)
    return records


def socket_snapshot():
    return {
        "tcp": socket_records(command("ss", "-tinep", "state", "established", limit=262144), "tcp"),
        "udp": socket_records(command("ss", "-uanemp", limit=262144), "udp"),
    }


def socket_deltas(before, after, report):
    for protocol, prefix, host_key in (("tcp", "tcpSocketRetrans", "tcpRetrans"),
                                       ("udp", "udpSocketDrop", "udpErrors")):
        first, last = before[protocol], after[protocol]
        if first is None or last is None:
            continue
        totals = {group: 0 for group in (*SOCKET_GROUPS.values(), "Other", "Unknown")}
        matched = 0
        for key in first.keys() & last.keys():
            owner, count = last[key]
            previous_owner, old = first[key]
            if count < old or previous_owner != owner:
                continue
            matched += 1
            totals[owner] += count - old
        for group, value in totals.items():
            report[prefix + group] = value
        report[prefix + "Matched"] = matched
        report[prefix + "Unmatched"] = len(first.keys() ^ last.keys()) + len(first.keys() & last.keys()) - matched
        if host_key in report:
            report[prefix + "Residual"] = max(0, report[host_key] - sum(totals.values()))


class SafetyAbort(Exception):
    def __init__(self, code):
        self.code = code


def service_state():
    output = command("systemctl", "show", "--property=Id,ActiveState", *SERVICES, timeout=1)
    if not output:
        return None
    units = {}
    for block in output.strip().split(b"\n\n"):
        values = dict(line.split(b"=", 1) for line in block.splitlines() if b"=" in line)
        units[values.get(b"Id")] = values.get(b"ActiveState")
    states = tuple(units.get((name + ".service").encode()) for name in SERVICES)
    return states if all(states) else None


def guarded_transfer(args, data, baseline, baseline_rtt):
    """Check production health throughout curl's bounded lifetime."""
    deadline = time.monotonic() + 27
    misses = 0
    with subprocess.Popen(args, stdin=subprocess.PIPE if data is not None else subprocess.DEVNULL,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as child:
        try:
            while True:
                if available() < 160 or os.getloadavg()[0] > (os.cpu_count() or 1):
                    raise SafetyAbort(1)
                if service_state() != baseline or baseline is None or baseline[0] != b"active":
                    raise SafetyAbort(2)
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise SafetyAbort(3)
                try:
                    output, _ = child.communicate(input=data, timeout=min(1, remaining))
                    return output if child.returncode == 0 else None
                except subprocess.TimeoutExpired:
                    data = None
                sample = command("ping", "-n", "-c", "1", "-W", "1", "1.1.1.1", timeout=1.3)
                match = re.search(rb"time[=<]([0-9.]+) ms", sample or b"")
                misses = misses + 1 if not match or float(match[1]) > min(200, max(25, baseline_rtt * 3)) else 0
                if misses >= 3:
                    raise SafetyAbort(4)
        finally:
            if child.poll() is None:
                child.kill()
                child.wait()


def transfer(direction, baseline=None, baseline_rtt=0):
    rate, size = LIMITS[direction]
    # Pin the verified public address so DNS cannot redirect curl to an internal host.
    result = command("getent", "ahostsv4", ENDPOINT)
    if not result:
        return None
    try:
        address = ipaddress.IPv4Address(result.split()[0].decode())
    except (ValueError, IndexError):
        return None
    if not address.is_global:
        return None
    args = ["curl", "-q", "--noproxy", "*", "--proto", "=https", "--ipv4", "--resolve",
            f"{ENDPOINT}:443:{address}", "--max-redirs", "0", "--connect-timeout", "5",
            "--max-time", "25", "--limit-rate", str(rate), "--max-filesize", str(size),
            "--silent", "-o", "/dev/null", "-w",
            "%{http_code} %{size_download} %{size_upload} %{time_total}"]
    upload = direction == "upload"
    if upload:
        args += ["--data-binary", "@-"]
    args.append("https://" + ENDPOINT + ("/__up" if upload else f"/__down?bytes={size}"))
    reply = guarded_transfer(args, bytes(size) if upload else None, baseline, baseline_rtt)
    try:
        status, down, up, elapsed = reply.split()
        duration = float(elapsed)
        if status == b"200" and int(up if upload else down) == size and 0 < duration <= 25:
            return size, round(duration * 1000)
    except (AttributeError, ValueError):
        pass
    return None


def dns(report):
    for label, flag in (("dnsColdMs", "--cache=no"), ("dnsWarmMs", "--cache=yes")):
        samples = []
        for host in ("www.youtube.com", "www.instagram.com"):
            for record in ("A", "AAAA"):
                start = time.monotonic()
                reply = command("resolvectl", "query", flag, "--type=" + record, host)
                report["dnsSamples"] = report.get("dnsSamples", 0) + 1
                if reply:
                    samples.append((time.monotonic() - start) * 1000)
                else:
                    report["dnsFailures"] = report.get("dnsFailures", 0) + 1
        if samples:
            report[label] = round(statistics.median(samples))
            report[label.replace("Ms", "WorstMs")] = round(max(samples))


def network_context(report, dev):
    for label, args in (("ipv4", ("-4",)), ("ipv6", ("-6",))):
        routes = command("ip", "-j", *args, "route", "show", "default")
        if routes is not None:
            report[label] = int(bool(json.loads(routes)))
    if dev:
        qdisc = command("tc", "-j", "-s", "qdisc", "show", "dev", dev)
        if qdisc:
            report["queueDrops"] = sum(int(q.get("drops", 0)) for q in json.loads(qdisc) if q.get("root"))
        probe = command("ping", "-n", "-4", "-c", "3", "-M", "do", "-s",
                        str(min(1472, max(0, report["mtu"] - 28))), "-w", "4", "1.1.1.1",
                        timeout=5, allow_failure=True)
        loss = re.search(rb"([\d.]+)% packet loss", probe or b"")
        if loss:
            report["pmtuProbeLossPct"] = float(loss[1])
    curl = command("curl", "--version")
    if curl:
        report["http3Tool"] = int(bool(re.search(rb"^Features:.*\bHTTP3\b", curl, re.M)))
    try:
        xray = json.loads(Path("/etc/papa-net/xray.json").read_text())
        records = xray.get("inbounds", [])
        report.update(xrayReal=sum(i.get("streamSettings", {}).get("security") == "reality" for i in records),
                      xrayXhttp=sum(i.get("streamSettings", {}).get("network") == "xhttp" for i in records),
                      xrayWs=sum(i.get("streamSettings", {}).get("network") == "ws" for i in records),
                      xraySs=sum(i.get("protocol") == "shadowsocks" for i in records),
                      xrayCustomDns=int("dns" in xray))
    except (OSError, ValueError, TypeError):
        pass
    try:
        hy = json.loads(Path("/etc/papa-net/hy.json").read_text())
        report["hyQuicOverride"] = int("quic" in hy)
    except (OSError, ValueError, TypeError):
        pass
    if report["wireguard"]:
        report["wgMtu"] = int(Path("/sys/class/net/papanetwg/mtu").read_text())
    udp = command("ss", "-unapm")
    if udp is not None:
        # Only count sockets and drops. Never return endpoints or process details.
        counts = [int(item) for item in re.findall(rb",d(\d+)\)", udp)]
        report.update(udpSocketsWithDrops=sum(value > 0 for value in counts),
                      udpSocketDrops=sum(counts))


def upstream_dns(report):
    result = command("resolvectl", "dns")
    if not result:
        return
    addresses = []
    for line in result.decode(errors="ignore").splitlines():
        for token in line.partition(":")[2].split():
            try:
                address = ipaddress.ip_address(token.split("#")[0])
                if address.is_global and str(address) not in addresses:
                    addresses.append(str(address))
            except ValueError:
                continue
    if not addresses:
        return
    if not shutil.which("host"):
        return
    for transport, flag in (("dnsUdpMs", "-U"), ("dnsTcpMs", "-T")):
        samples = []
        for address in addresses[:2]:
            for record in ("A", "AAAA"):
                start = time.monotonic()
                result = command("host", flag, "-W", "1", "-R", "1", "-t", record,
                                 "www.youtube.com", address, timeout=2)
                report["dnsUpstreamSamples"] = report.get("dnsUpstreamSamples", 0) + 1
                if result:
                    samples.append((time.monotonic() - start) * 1000)
                else:
                    report["dnsUpstreamFailures"] = report.get("dnsUpstreamFailures", 0) + 1
        if samples:
            report[transport] = round(statistics.median(samples))


def https_phases(report):
    samples = []
    for host in ("www.youtube.com", "www.instagram.com"):
        for family in ("--ipv4", "--ipv6"):
            if family == "--ipv6" and report.get("ipv6") != 1:
                continue
            values = command("curl", "-q", "--noproxy", "*", "--proto", "=https", "--head",
                             family, "--fail", "--silent", "--max-time", "4", "-o", "/dev/null",
                             "-w", "%{time_namelookup} %{time_connect} %{time_appconnect} %{time_starttransfer} %{time_total}",
                             "https://" + host, timeout=5)
            try:
                row = list(map(float, values.split()))
                if len(row) != 5 or any(not 0 <= n <= 5 for n in row) or row != sorted(row):
                    raise ValueError()
                samples.append(row)
            except (ValueError, AttributeError):
                report["httpsFailures"] = report.get("httpsFailures", 0) + 1
    for index, key in enumerate(("httpsDnsMs", "httpsTcpMs", "httpsTlsMs", "httpsFirstMs", "httpsTotalMs")):
        if samples:
            report[key] = round(statistics.median(row[index] for row in samples) * 1000)


def latency(label):
    text = command("ping", "-n", "-c", "8", "-i", "0.4", "-w", "5", "1.1.1.1", timeout=6)
    if not text:
        return {}
    loss = re.search(rb"([\d.]+)% packet loss", text)
    rtt = re.search(rb" = [\d.]+/([\d.]+)/[\d.]+/([\d.]+) ms", text)
    data = {label + "LossPct": float(loss[1])} if loss else {}
    if rtt:
        data.update({label + "RttMs": float(rtt[1]), label + "JitterMs": float(rtt[2])})
    return data


def collect(kind):
    started, before, initial_cpu, boot_id = time.monotonic(), counters(), cpu(), boot()
    report = {"availableMiB": available(), "stub": int(os.path.realpath("/etc/resolv.conf") ==
                                                       "/run/systemd/resolve/stub-resolv.conf")}
    for name in ("xray", "hysteria"):
        report[name] = int(command("systemctl", "is-active", "papa-net-" + name) == b"active\n")
    report["wireguard"] = int(Path("/sys/class/net/papanetwg").exists())
    initial_sockets = socket_snapshot() if kind in ("advanced", "transfer") else None
    dev = ""
    route = command("ip", "-j", "route", "show", "default")
    if route:
        dev = next(iter(json.loads(route)), {}).get("dev", "")
        if re.fullmatch(r"[a-zA-Z0-9_.-]+", dev):
            report["mtu"] = int((Path("/sys/class/net") / dev / "mtu").read_text())
    if kind == "advanced":
        network_context(report, dev)
        dns(report)
        upstream_dns(report)
        https_phases(report)
        trace = command("traceroute", "-n", "-T", "-p", "443", "-q", "1", "-w", "1",
                        "-m", "8", "www.youtube.com", timeout=10)
        if trace:
            hops = [line for line in trace.splitlines() if re.match(rb"^\s*\d+\s", line)]
            report.update(pathHops=len(hops), pathReplies=sum(b" ms" in line for line in hops))
    if kind == "transfer":
        report.update(latency("idle"))
        baseline = service_state()
        report.update(downloadCapBps=LIMITS["download"][0], uploadCapBps=LIMITS["upload"][0])
        for direction in LIMITS:
            if (available() < 160 or os.getloadavg()[0] > (os.cpu_count() or 1) or
                    not baseline or baseline[0] != b"active" or report.get("idleLossPct", 100) > 25):
                report.update(transferFailures=1, safetyAbort=5)
                break
            try:
                if direction == "download":
                    with ThreadPoolExecutor(max_workers=1) as pool:
                        ping = pool.submit(latency, "loaded")
                        result = transfer(direction, baseline, report.get("idleRttMs", 0))
                        report.update(ping.result())
                else:
                    result = transfer(direction, baseline, report.get("idleRttMs", 0))
            except SafetyAbort as exc:
                report.update(safetyAbort=exc.code, transferFailures=1)
                break
            if result is None:
                report["transferFailures"] = report.get("transferFailures", 0) + 1
                break
            report[direction + "Bytes"], report[direction + "Ms"] = result
    if time.monotonic() - started < 2:
        time.sleep(2 - (time.monotonic() - started))
    final, final_cpu = counters(), cpu()
    if boot() == boot_id:
        for key, source in (("tcpOut", "TcpOutSegs"), ("tcpRetrans", "TcpRetransSegs"),
                            ("udpErrors", "UdpRcvbufErrors"), ("softnetDrops", "softnetDrops"),
                            ("softnetSqueeze", "softnetSqueeze")):
            if source in before and source in final and final[source] >= before[source]:
                report[key] = final[source] - before[source]
        delta = [b - a for a, b in zip(initial_cpu, final_cpu)]
        if min(delta) >= 0 and sum(delta) > 0:
            report.update(stealPct=round(100 * delta[7] / sum(delta), 2),
                          softirqPct=round(100 * delta[6] / sum(delta), 2))
        if initial_sockets:
            socket_deltas(initial_sockets, socket_snapshot(), report)
    report["elapsedMs"] = round((time.monotonic() - started) * 1000)
    return report


def regression(before, after):
    # Require matched successful controls. Treat missing post-trial evidence as unsafe.
    for key in ("idleLossPct", "loadedLossPct", "idleRttMs", "loadedRttMs",
                "dnsWarmMs", "dnsWarmWorstMs", "dnsColdMs", "dnsColdWorstMs",
                "httpsTotalMs", "tcpRetrans", "tcpOut"):
        if key not in before or key not in after:
            return True
    if any(sample.get("dnsSamples") != 8 or sample.get("dnsFailures") or
           sample.get("httpsFailures") for sample in (before, after)):
        return True
    for key in ("idleLossPct", "loadedLossPct", "dnsFailures", "httpsFailures",
                "dnsUpstreamFailures", "udpErrors", "softnetDrops"):
        if after.get(key, 0) > before.get(key, 0):
            return True
    for key in ("idleRttMs", "loadedRttMs", "dnsWarmMs", "dnsWarmWorstMs",
                "dnsColdMs", "dnsColdWorstMs", "httpsTotalMs"):
        if after[key] > before[key] + max(5, before[key] * .15):
            return True
    if not before["tcpOut"] or not after["tcpOut"] or (
            after["tcpRetrans"] / after["tcpOut"] > before["tcpRetrans"] / before["tcpOut"] + .005):
        return True
    for direction, (cap, size) in LIMITS.items():
        for sample in (before, after):
            if (sample.get(direction + "Bytes") != size or sample.get(direction + "CapBps") != cap
                    or not sample.get(direction + "Ms") or sample.get("transferFailures")):
                return True
        if after[direction + "Ms"] > before[direction + "Ms"] * 1.1:
            return True
    return False


def cdn_probe(host, target, ip):
    """Verified TLS and a bounded HTTP/1.1 handshake. Never send a VLESS identity."""
    import base64
    import hashlib
    port = target["port"]
    path = target["path"]
    if not re.fullmatch(r"/[!-~]{0,200}", path) or "#" in path:
        return {}
    address = f"[{ip}]" if ":" in ip else ip
    args = ["curl", "-q", "--silent", "--noproxy", "*", "--proto", "=https", "--http1.1", "--globoff",
            "--path-as-is", "--connect-timeout", "2", "--max-time", "3",
            "--limit-rate", "32k", "--max-filesize", "16384", "--output", "/dev/null",
            "--dump-header", "-", "--write-out", "\n%{time_starttransfer}",
            "--resolve", f"{host}:{port}:{address}"]
    ws = target["transport"] == "ws"
    if ws:
        key = base64.b64encode(os.urandom(16)).decode()
        args.extend(["-H", "Connection: Upgrade", "-H", "Upgrade: websocket",
                     "-H", "Sec-WebSocket-Version: 13", "-H", "Sec-WebSocket-Key: " + key])
    raw = command(*args, f"https://{host}:{port}{path}", timeout=4, allow_failure=True, limit=16384)
    status = re.match(rb"HTTP/1\.[01] (\d{3})", raw or b"")
    if not status:
        return {}
    result = {"": int(status[1]), "Ray": int(bool(re.search(rb"(?im)^cf-ray:\s*\S", raw)))}
    timing = re.search(rb"\n(\d+\.\d+)$", raw)
    if timing:
        result["Ms"] = round(float(timing[1]) * 1000)
    if ws:
        expected = base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest())
        accept = re.search(rb"(?im)^sec-websocket-accept:[ \t]*([^\s]+)", raw)
        result["Upgrade"] = int(result[""] == 101 and bool(accept) and accept[1] == expected
                                and bool(re.search(rb"(?im)^upgrade:[ \t]*websocket\s*$", raw)))
    return result


def cdn_socket_stats(port):
    # A snapshot of existing sessions, including any non-Cloudflare peers on the port.
    raw = command("ss", "-tin", "state", "established", "sport", "=", f":{port}", limit=65536)
    if raw is None:
        return {}
    samples = re.findall(rb"\brtt:([\d.]+)/", raw)
    result = {"Sockets": len(samples)}
    if samples:
        result["Rtt"] = round(statistics.median(float(x) for x in samples), 2)
        result["Retrans"] = sum(int(x) for x in re.findall(rb"\bretrans:\d+/(\d+)", raw))
        for field in ("mss", "cwnd"):
            values = re.findall(rb"\b" + field.encode() + rb":(\d+)", raw)
            if values:
                result[field.capitalize()] = statistics.median(int(x) for x in values)
    return result


def cdn_checks(cdn):
    host = cdn["host"]
    result = {"cdnTotal": cdn["total"], "cdnChecked": 0}
    if not re.fullmatch(r"(?=.{1,253}$)(?:[a-zA-Z0-9-]+\.)+[a-zA-Z][a-zA-Z0-9-]*", host):
        return dict(result, cdnError=1)
    try:
        inbounds = state.load(Path("/etc/papa-net/xray.json"))["inbounds"]
    except (OSError, ValueError, KeyError):
        return dict(result, cdnError=1)
    # Pin a public address from the registered hostname. Never follow redirects or use a proxy.
    records = command("getent", "ahosts", host, timeout=3, limit=8192) or b""
    edge = None
    for row in records.splitlines():
        try:
            ip = ipaddress.ip_address(row.split()[0].decode("ascii"))
        except (ValueError, IndexError):
            continue
        if ip.is_global and not ip.is_multicast and not ip.is_reserved:
            edge = str(ip)
            break
    for index, target in enumerate(cdn["targets"][:2], 1):
        port, network = target["port"], target["transport"]
        if port not in (443, 2053, 2083, 2087, 2096, 8443) or network not in ("ws", "xhttp"):
            return dict(result, cdnError=1)
        prefix = f"cdn{index}"
        result[prefix + "Port"] = port
        result[prefix + "Ws"] = int(network == "ws")
        inbound = next((i for i in inbounds if i.get("port") == port), {})
        stream = inbound.get("streamSettings", {})
        certs = stream.get("tlsSettings", {}).get("certificates", [])
        match = (inbound.get("protocol") == "vless" and stream.get("security") == "tls"
                 and stream.get("network") == network
                 and stream.get(network + "Settings", {}).get("path") == target["path"]
                 and any(c.get("certificateFile") == f"/etc/papa-net/tls/{host}/fullchain.pem" for c in certs))
        result[prefix + "Match"] = int(match)
        result["cdnChecked"] += 1
        if not match:
            continue
        result.update({prefix + k: v for k, v in cdn_socket_stats(port).items()})
        for label, address in (("Local", "127.0.0.1"), ("Edge", edge)):
            if not address:
                continue
            reply = cdn_probe(host, target, address)
            result.update({prefix + label + k: v for k, v in reply.items() if k != "Ray"})
            if label == "Edge":
                result[prefix + "Ray"] = reply.get("Ray", 0)
    return result


def limit_worker():
    import resource
    os.nice(5)
    for key, ceiling in ((resource.RLIMIT_AS, 256 * 1024 * 1024), (resource.RLIMIT_CPU, 60)):
        soft, hard = resource.getrlimit(key)
        bound = min(n for n in (soft, hard, ceiling) if n != resource.RLIM_INFINITY)
        resource.setrlimit(key, (bound, bound))


def cycle(job_id, origin, output, cdn=None):
    import optimizer_dns as dns_engine
    started = time.monotonic()
    before, after, report = {}, {}, {}
    result = dict(id=job_id, status="running", before=before, after=after, report=report)

    def stage(number, timeout=100):
        if time.monotonic() >= result.get("localDeadline", float("inf")):
            raise TimeoutError()
        result.update(step=number, stepAt=round(time.time() * 1000),
                      localDeadline=time.monotonic() + timeout)
        state.save(output, result)
        if number <= 7:
            if available() < 160 or os.getloadavg()[0] > (os.cpu_count() or 1):
                report["safetyAbort"] = 1
                raise SafetyAbort(1)
            if number in (3, 5, 6, 7) and services != dns_engine.running_services():
                report["safetyAbort"] = 2
                raise SafetyAbort(2)

    def finish(status):
        report["elapsedMs"] = round((time.monotonic() - started) * 1000)
        result["status"] = status
        return result

    def check_cdn(sample, phase):
        result["cdnStage"] = phase
        stage(2 if phase == 1 else 7)
        try:
            sample.update(cdn_checks(cdn))
        except (OSError, ValueError, TypeError, KeyError):
            sample["cdnError"] = 1
        result.pop("cdnStage")

    def rollback():
        restored = dns_engine.recover(job_id)
        return "rolled_back" if restored and dns_engine.health(origin) else "manual_recovery"

    try:
        stage(1)
        baseline = collect("observe")
        before.update(baseline)
        services = dns_engine.running_services()
        stage(2)
        before.update(collect("advanced"))
        if cdn:
            check_cdn(before, 1)
        stage(3)
        transfer_before = collect("transfer")
        for key in ("tcpRetrans", "tcpOut"):
            before.pop(key, None)
        before.update(transfer_before)
        if before.get("transferFailures"):
            report["dnsReason"] = 9
            return finish("inconclusive")
        stage(4)
        eligible = not regression(before, before)
        stage(5, 145)
        if eligible:
            status, evidence = dns_engine.start_trial(job_id, origin, lambda: stage(6, 145))
            report.update(evidence)
            if status == "manual_recovery":
                return finish(status)
        else:
            status = "inconclusive"
            report["dnsReason"] = 10
        stage(7)
        after.update(collect("advanced"))
        if status == "trial" and dns_engine.journal().get("phase") != "trial":
            report["dnsReason"] = 11
            return finish(rollback())
        stage(7)
        for key in ("tcpRetrans", "tcpOut"):
            after.pop(key, None)
        after.update(collect("transfer"))
        if cdn and status == "trial":
            check_cdn(after, 2)
        stage(8)
        worse = regression(before, after)
        if cdn and status == "trial" and any(
                before.get(k) == 1 and after.get(k) != 1 for k in
                ("cdn1LocalUpgrade", "cdn1EdgeUpgrade", "cdn2LocalUpgrade", "cdn2EdgeUpgrade")):
            report["cdnRegression"] = 1
            worse = True
        report["regression"] = int(worse)
        stage(9)
        if status == "trial":
            if (worse or services != dns_engine.running_services() or not dns_engine.health(origin)
                    or dns_engine.journal().get("phase") != "trial"):
                report["dnsReason"] = 11
                status = rollback()
        elif status == "rolled_back" and not dns_engine.health(origin):
            status = "manual_recovery"
        elif status == "inconclusive" and not after.get("transferFailures") and eligible:
            status = "complete"
        stage(10)
        return finish(status)
    except Exception:
        record = dns_engine.journal()
        if record.get("id") == job_id:
            report["dnsReason"] = 12
            return finish(rollback())
        return finish("failed")


if __name__ == "__main__":
    kind, job_id, output, *extra = sys.argv[1:]
    if kind not in ("observe", "advanced", "transfer", "dns-optimize", "dns-rollback", "cycle"):
        sys.exit(2)
    result = {"id": job_id, "status": "failed"}
    try:
        limit_worker()
        if kind == "cycle":
            result = cycle(job_id, extra[0], output, json.loads(extra[2]) if len(extra) > 2 else None)
        elif kind == "dns-optimize":
            from optimizer_dns import start_trial
            status, report = start_trial(job_id, extra[0])
            result.update(status=status, report=report)
        elif kind == "dns-rollback":
            from optimizer_dns import locked, journal, restore, health
            with locked():
                current = journal()
                restored = current.get("id") == extra[1] and restore(current, allow_committed=True)
            result.update(status="rolled_back" if restored and health(extra[0]) else "manual_recovery")
        else:
            result.update(report=collect(kind), status="complete")
    except Exception:
        if kind in ("dns-optimize", "cycle"):
            try:
                from optimizer_dns import recover
                if recover(job_id):
                    result["status"] = "rolled_back"
            except Exception:
                result["status"] = "manual_recovery"
    state.save(output, result)

PAPA_OPTIMIZER_SOURCE
  cat >"$WORK/optimizer_dns.py" <<'PAPA_OPTIMIZER_DNS_SOURCE'
"""The registered DNS candidate. A separate systemd timer can undo an uncommitted trial."""
import contextlib
import ctypes
import json
import os
import stat
import subprocess
import sys
import time
from pathlib import Path
from urllib.parse import urlsplit

import state

ROOT = Path("/var/lib/papa-net/optimizer-dns")
RESOLV = Path("/etc/resolv.conf")
STUB = "/run/systemd/resolve/stub-resolv.conf"
UPSTREAM = "/run/systemd/resolve/resolv.conf"
VERSION = 1


def fingerprint(path):
    try:
        info = path.lstat()
        if stat.S_ISLNK(info.st_mode):
            return [info.st_dev, info.st_ino, info.st_ctime_ns, os.readlink(path)]
    except FileNotFoundError:
        pass
    return None


def same_link(path, expected):
    actual = fingerprint(path)
    # A rename may change ctime. The original device/inode and exact link text bind the change.
    return bool(actual and expected and actual[:2] == expected[:2] and actual[3] == expected[3])


def eligible(path=RESOLV):
    entry = fingerprint(path)
    if not entry:
        return False
    raw = Path(entry[3])
    target = raw if raw.is_absolute() else path.parent / raw
    return os.path.normpath(target) == UPSTREAM


def exchange(left, right):
    """Atomically exchange two paths on a Linux filesystem that supports it."""
    libc = ctypes.CDLL(None, use_errno=True)
    rename = getattr(libc, "renameat2", None)
    if rename is None:
        raise OSError("Atomic exchange is unavailable")
    rename.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
    rename.restype = ctypes.c_int
    if rename(-100, os.fsencode(left), -100, os.fsencode(right), 2) != 0:
        code = ctypes.get_errno()
        raise OSError(code, os.strerror(code))


@contextlib.contextmanager
def locked():
    import fcntl
    ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (ROOT / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def journal():
    path = ROOT / "transaction.json"
    return state.load(path) if path.exists() else {}


def save(record):
    state.save(ROOT / "transaction.json", record)


def sync_directory(path):
    fd = os.open(path, os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def restore(record, allow_committed=False):
    phase = record.get("phase")
    if phase not in ("prepared", "trial", "committed"):
        return phase == "restored"
    if phase == "committed" and not allow_committed:
        return False
    backup = ROOT / "resolver.original"
    if not same_link(RESOLV, record.get("installed")):
        if same_link(RESOLV, record.get("original")):
            record["phase"] = "restored"
        else:
            record["phase"] = "drift"
        save(record)
        return record["phase"] == "restored"
    if not same_link(backup, record.get("backup")):
        record["phase"] = "drift"
        save(record)
        return False
    temp = RESOLV.parent / (".papa-dns-restore-" + record["id"])
    if temp.exists() or temp.is_symlink():
        temp.unlink()
    os.link(backup, temp, follow_symlinks=False)
    exchange(temp, RESOLV)
    if not same_link(temp, record.get("installed")):
        if same_link(RESOLV, record.get("backup")):
            exchange(temp, RESOLV)
        record["phase"] = "drift"
        save(record)
        return False
    temp.unlink()
    sync_directory(RESOLV.parent)
    record["phase"] = "restored"
    save(record)
    return True


def recover(job_id=None):
    with locked():
        record = journal()
        if job_id is not None and record.get("id") != job_id:
            return False
        return restore(record)


def commit(job_id):
    with locked():
        record = journal()
        if record.get("id") != job_id or not same_link(RESOLV, record.get("installed")):
            return False
        if record.get("phase") == "committed":
            return True
        if record.get("phase") != "trial" or time.time() >= record["deadline"]:
            restore(record)
            return False
        record["phase"] = "committed"
        save(record)
        return True


def run(*args, timeout=3):
    try:
        return subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                              check=True, timeout=timeout).stdout[:4096]
    except (OSError, subprocess.SubprocessError):
        return None


def stub_ready():
    return (run("systemctl", "is-active", "systemd-resolved") == b"active\n" and
            Path(STUB).is_file() and
            run("host", "-W", "1", "-R", "1", "-t", "A", "www.youtube.com", "127.0.0.53") is not None)


def health(origin):
    parsed = urlsplit(origin)
    if parsed.scheme != "https" or not parsed.hostname or parsed.username or parsed.password:
        return False
    result = run("curl", "-q", "--noproxy", "*", "--proto", "=https", "--fail", "--silent",
                 "--max-time", "4", origin.rstrip("/") + "/health", timeout=5)
    try:
        return json.loads(result or b"{}").get("ok") is True
    except (ValueError, AttributeError):
        return False


def running_services():
    return tuple(run("systemctl", "is-active", name) == b"active\n" for name in
                 ("papa-net-agent", "papa-net-xray", "papa-net-hysteria", "systemd-resolved"))


def measure():
    """Two rounds of A and AAAA requests via libc DNS, and new HTTPS connections."""
    rounds = []
    for _ in range(2):
        dns_times, first_bytes = [], []
        for host in ("www.youtube.com", "www.instagram.com"):
            for family in ("AF_INET", "AF_INET6"):
                code = ("import socket,sys; socket.getaddrinfo(sys.argv[1],443,"
                        "getattr(socket,sys.argv[2]),socket.SOCK_STREAM)")
                started = time.monotonic()
                if run(sys.executable, "-c", code, host, family, timeout=5) is None:
                    return None
                dns_times.append(round((time.monotonic() - started) * 1000))
            result = run("curl", "-q", "--noproxy", "*", "--proto", "=https", "--silent", "--fail",
                         "--head", "--max-time", "5", "-o", "/dev/null", "-w", "%{time_starttransfer}",
                         "https://" + host, timeout=6)
            try:
                duration = float(result)
                if not 0 < duration <= 5:
                    return None
                first_bytes.append(round(duration * 1000))
            except (TypeError, ValueError):
                return None
        rounds.append((max(dns_times), max(first_bytes)))
    return rounds


def decision(before, after):
    if not before or not after or len(before) != 2 or len(after) != 2:
        return False
    return all(old_dns - new_dns >= max(15, old_dns * 0.2) and
               new_first <= old_first + max(50, old_first * 0.15)
               for (old_dns, old_first), (new_dns, new_first) in zip(before, after))


def start_trial(job_id, origin, on_apply=None):
    current = fingerprint(RESOLV)
    if current and os.path.realpath(RESOLV) == STUB:
        return "inconclusive", {"dnsReason": 8}
    if not eligible(RESOLV):
        return "inconclusive", {"dnsReason": 1}
    original = fingerprint(RESOLV)
    baseline_services = running_services()
    if not baseline_services[0] or not stub_ready() or not health(origin):
        return "inconclusive", {"dnsReason": 2}
    before = measure()
    if not before:
        return "inconclusive", {"dnsReason": 3}
    if on_apply:
        on_apply()
    with locked():
        if fingerprint(RESOLV) != original or journal().get("phase") in ("prepared", "trial", "committed", "drift"):
            return "inconclusive", {"dnsReason": 4}
        backup = ROOT / "resolver.original"
        backup.unlink(missing_ok=True)
        # An exact symlink backup on the same filesystem is required for the atomic restore.
        try:
            os.link(RESOLV, backup, follow_symlinks=False)
        except OSError:
            return "inconclusive", {"dnsReason": 5}
        sync_directory(ROOT)
        temp = RESOLV.parent / (".papa-dns-trial-" + job_id)
        temp.symlink_to(STUB)
        record = {"id": job_id, "phase": "prepared", "candidate": VERSION,
                  "original": original, "backup": fingerprint(backup), "installed": fingerprint(temp),
                  "deadline": time.time() + 155}
        try:
            save(record)
            timer = run("systemd-run", "--quiet", "--unit=papa-net-dns-" + job_id,
                        "--on-active=150s", "--timer-property=AccuracySec=1s", sys.executable,
                        str(Path(__file__).resolve()), "recover", job_id)
            if timer is None or not same_link(RESOLV, original):
                restore(record)
                return "inconclusive", {"dnsReason": 6}
            exchange(temp, RESOLV)
            if not same_link(temp, original):
                if same_link(RESOLV, record["installed"]):
                    exchange(temp, RESOLV)
                record["phase"] = "drift"
                save(record)
                return "manual_recovery", {"dnsReason": 4}
            sync_directory(RESOLV.parent)
            record["phase"] = "trial"
            save(record)
        finally:
            if same_link(temp, record["installed"]) or same_link(temp, original):
                temp.unlink(missing_ok=True)
    after = measure()
    report = {"dnsBeforeMs": max(x[0] for x in before),
              "httpsBeforeMs": max(x[1] for x in before), "dnsTrialWindows": 2}
    if after:
        report.update(dnsAfterMs=max(x[0] for x in after), httpsAfterMs=max(x[1] for x in after))
    if not decision(before, after) or running_services() != baseline_services or not health(origin):
        report["dnsReason"] = 7
        return ("rolled_back" if recover(job_id) else "manual_recovery"), report
    return "trial", report


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "recover":
        recover(sys.argv[2])

PAPA_OPTIMIZER_DNS_SOURCE
  cat >"$WORK/wireguard.py" <<'PAPA_WIREGUARD_SOURCE'
"""Manage the dedicated PAPA NET kernel WireGuard interface."""
import base64
import ipaddress
import json
import subprocess
from pathlib import Path

IFACE = 'papanetwg'
TABLE = 'papa_net_wg'
FORWARD = Path('/proc/sys/net/ipv4/ip_forward')
STATE = Path('/run/papa-net-wg-forward')


def run(*args, data=None, check=True):
    return subprocess.run(args, input=data, text=True, capture_output=True, timeout=10, check=check)


def _key(value):
    if len(base64.b64decode(value, validate=True)) != 32:
        raise ValueError('invalid WireGuard key')
    return value


def validate(config):
    network = ipaddress.IPv4Interface(config['address'])
    if not network.ip.is_private or network.ip == network.network.network_address:
        raise ValueError('invalid WireGuard subnet')
    if not (1 <= int(config['port']) <= 65535 and 1280 <= int(config['mtu']) <= 1500):
        raise ValueError('invalid WireGuard port or MTU')
    allowed = {network.ip}
    for peer in config['peers']:
        _key(peer['publicKey'])
        client = ipaddress.IPv4Interface(peer['address'])
        if client.network.prefixlen != 32 or client.ip not in network.network or client.ip in allowed or client.ip in (network.network.network_address, network.network.broadcast_address):
            raise ValueError('invalid WireGuard peer address')
        allowed.add(client.ip)
    _key(config['privateKey'])
    return network


def exists():
    return run('ip', 'link', 'show', 'dev', IFACE, check=False).returncode == 0


def teardown():
    if exists():
        run('ip', 'link', 'delete', 'dev', IFACE)
    if run('nft', 'list', 'table', 'ip', TABLE, check=False).returncode == 0:
        run('nft', 'delete', 'table', 'ip', TABLE)
    if STATE.exists():
        if STATE.read_text().strip() == '0' and FORWARD.read_text().strip() == '1':
            FORWARD.write_text('0\n')
        STATE.unlink()


def _sync(config):
    lines = ['[Interface]', f"PrivateKey = {config['privateKey']}", f"ListenPort = {int(config['port'])}"]
    for peer in config['peers']:
        lines.extend(['[Peer]', f"PublicKey = {peer['publicKey']}", f"AllowedIPs = {peer['address']}"])
    run('wg', 'syncconf', IFACE, '/dev/stdin', data='\n'.join(lines) + '\n')


def apply(config, previous=None):
    if not config:
        if previous:
            teardown()
        return
    network = validate(config)
    if exists() and previous and config == previous:
        return
    if exists() and previous and config['address'] == previous['address']:
        _sync(config)
        run('ip', 'link', 'set', 'dev', IFACE, 'mtu', str(config['mtu']))
        return
    if exists() and not previous:
        raise RuntimeError('WireGuard interface name already in use')
    if previous:
        teardown()
    route = json.loads(run('ip', '-j', 'route', 'show', 'default').stdout)
    uplinks = {r.get('dev') for r in route}
    if len(uplinks) != 1:
        raise ValueError('WireGuard requires an unambiguous default IPv4 route')
    uplink = uplinks.pop()
    if not uplink or any(not (c.isascii() and (c.isalnum() or c in '_.-')) for c in uplink):
        raise ValueError('unsupported uplink interface name')
    if any(ipaddress.ip_network(r['dst'], strict=False).overlaps(network.network)
           for r in json.loads(run('ip', '-j', 'route', 'show').stdout) if r.get('dst', 'default') != 'default'):
        raise ValueError('WireGuard subnet overlaps an existing route')
    old = FORWARD.read_text().strip()
    if old not in ('0', '1') or STATE.exists():
        raise ValueError('unexpected forwarding state')
    if run('nft', 'list', 'table', 'ip', TABLE, check=False).returncode == 0:
        raise RuntimeError('WireGuard firewall table already exists')
    run('ip', 'link', 'add', 'dev', IFACE, 'type', 'wireguard')
    try:
        STATE.write_text(old)
        run('nft', '-f', '-', data=f"""
table ip {TABLE} {{
 chain input {{
  type filter hook input priority filter; policy accept;
  iifname "{IFACE}" drop
 }}
 chain forward {{
  type filter hook forward priority filter; policy accept;
  iifname "{IFACE}" oifname != "{uplink}" drop
  iifname "{IFACE}" ip daddr {{ 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16, 224.0.0.0/3 }} drop
  oifname "{IFACE}" ct state != {{ established, related }} drop
 }}
 chain postrouting {{
  type nat hook postrouting priority srcnat; policy accept;
  iifname "{IFACE}" oifname "{uplink}" ip saddr {network.network} masquerade
 }}
}}
""")
        if old == '0':
            FORWARD.write_text('1\n')
        _sync(config)
        run('ip', 'addr', 'add', str(network), 'dev', IFACE)
        run('ip', 'link', 'set', 'dev', IFACE, 'mtu', str(config['mtu']), 'up')
    except Exception:
        teardown()
        raise


def counters(config):
    epoch = run('cat', f'/sys/class/net/{IFACE}/ifindex').stdout.strip()
    boot = Path('/proc/sys/kernel/random/boot_id').read_text().strip()
    ids = {p['publicKey']: p['id'] for p in config['peers']}
    usage = {}
    for row in run('wg', 'show', IFACE, 'transfer').stdout.splitlines():
        peer, rx, tx = row.split()
        if peer in ids:
            usage[ids[peer]] = [int(rx), int(tx)]
    return f'{boot}/{epoch}', usage

PAPA_WIREGUARD_SOURCE
  install -m 0644 "$WORK/wireguard.py" "$WORK/update.py" "$WORK/optimizer.py" "$WORK/optimizer_dns.py" "$WORK/metrics.py" "$WORK/agent.py" "$WORK/state.py" /usr/local/lib/papa-net/
  work="$WORK"
cat >"$work/deployment.py" <<'PAPA_DEPLOYMENT_PY'
"""Prepare an approved deployment without changing running proxy services."""
import ipaddress
import re
import shutil
import socket
import subprocess
import sys
import time
from pathlib import Path

import state

LIB = Path(__file__).parent
HELPER = LIB / 'prepare-deployment.sh'
HOST = re.compile(r'(?=.{1,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?', re.I)


def prepare(job):
    ip = str(ipaddress.IPv4Address(job['ip']))
    for engine in job['engines']:
        if engine in ('xray', 'hysteria'):
            if not (LIB / engine).is_file() or not Path(f'/etc/systemd/system/papa-net-{engine}.service').is_file():
                return 'failed', f'{engine}: required binary or systemd unit is missing. Install the protocol dependency in an approved maintenance window.'
        elif engine == 'wireguard':
            missing = [tool for tool in ('wg', 'nft') if not shutil.which(tool)]
            if missing:
                return 'failed', f'WireGuard: install required tools ({", ".join(missing)}), then submit the draft again.'
        else:
            return 'failed', 'The agent needs an upgrade to prepare the requested protocol engine.'
    for binding in job['ports']:
        port, transport = binding['port'], binding['transport']
        if type(port) is not int or not 1 <= port <= 65535 or transport not in ('tcp', 'udp'):
            raise ValueError('invalid port requirement')
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_STREAM if transport == 'tcp' else socket.SOCK_DGRAM) as probe:
                probe.bind(('0.0.0.0', port))
        except OSError as exc:
            return 'failed', f'{binding["protocol"]}: {port}/{transport} cannot bind ({exc.strerror}). Free that port or choose another port in the draft.'
    errors = []
    for host in job['hosts']:
        if not isinstance(host, str) or not HOST.fullmatch(host):
            raise ValueError('invalid certificate hostname')
        if job['expires'] <= time.time() * 1000:
            return 'failed', 'Deployment approval expired. Review and approve the draft again.'
        result = subprocess.run(
            ['timeout', '--kill-after=5s', '120s', 'bash', str(HELPER), host, ip],
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, errors='replace', check=False,
        )
        if result.returncode:
            detail = next((line for line in reversed(result.stdout.splitlines())
                           if line.startswith('PAPA NET preflight failed: ')), None)
            errors.append(detail or f'{host}: certificate preparation exited with code {result.returncode}. Check DNS, TCP port 80, and the Certbot log on the VPS.')
    return ('certificate', '\n'.join(errors)) if errors else ('ready', None)


if __name__ == '__main__':
    job = state.load(sys.argv[1])
    try:
        status, error = prepare(job)
    except (OSError, ValueError, KeyError) as exc:
        status, error = 'failed', f'Preparation failed ({type(exc).__name__}). Check agent dependencies and journal, then submit again.'
    state.save(sys.argv[2], {'id': job['id'], 'status': status, 'error': error})

PAPA_DEPLOYMENT_PY
cat >"$work/prepare-deployment.sh" <<'PAPA_DEPLOYMENT_SH'
set -euo pipefail
umask 077
PAPA_PREP_NO_INSTALL=1
# PAPA NET operating system compatibility layer (shared by Debian and Ubuntu).
# All detection functions are non-destructive. They only print and set variables.
papa_note() { echo "PAPA NET: $*"; }
papa_warn() { echo "PAPA NET warning: $*" >&2; }
papa_fail() { echo "PAPA NET preflight failed: $*" >&2; exit 1; }

papa_detect_os() {
  local file="${PAPA_OS_RELEASE_FILE:-/etc/os-release}"
  local ID="" VERSION_ID="" PRETTY_NAME="" VERSION_CODENAME=""
  [ -r "$file" ] || papa_fail "/etc/os-release is missing; cannot identify this Linux distribution."
  # shellcheck disable=SC1090
  . "$file"
  PAPA_OS_ID="${ID:-}"
  PAPA_OS_VERSION="${VERSION_ID:-}"
  PAPA_OS_NAME="${PRETTY_NAME:-${ID:-unknown} ${VERSION_ID:-}}"
  PAPA_OS_CODENAME="${VERSION_CODENAME:-}"
  case "$PAPA_OS_ID:$PAPA_OS_VERSION" in
    debian:12|debian:13|ubuntu:22.04|ubuntu:24.04|ubuntu:26.04)
      PAPA_OS_KEY="$PAPA_OS_ID:$PAPA_OS_VERSION" ;;
    *)
      papa_fail "unsupported operating system '${PAPA_OS_NAME}'. Supported: Debian 12, Debian 13, Ubuntu 22.04, Ubuntu 24.04, Ubuntu 26.04 (amd64 and arm64). No changes were made." ;;
  esac
  command -v apt-get >/dev/null 2>&1 || papa_fail "apt-get is required. No changes were made."
  command -v dpkg >/dev/null 2>&1 || papa_fail "dpkg is required. No changes were made."
}

papa_detect_arch() {
  local raw machine
  raw="$(dpkg --print-architecture 2>/dev/null || true)"
  [ -n "$raw" ] || raw="$(uname -m 2>/dev/null || true)"
  case "$raw" in
    amd64|x86_64) PAPA_ARCH=amd64; XRAY_ASSET=Xray-linux-64.zip; HY_ASSET=hysteria-linux-amd64 ;;
    arm64|aarch64) PAPA_ARCH=arm64; XRAY_ASSET=Xray-linux-arm64-v8a.zip; HY_ASSET=hysteria-linux-arm64 ;;
    *) papa_fail "unsupported CPU architecture '${raw:-unknown}'. Supported: amd64 (x86_64) and arm64 (aarch64). No changes were made." ;;
  esac
  machine="$(uname -m 2>/dev/null || true)"
  case "$machine" in
    x86_64|amd64) [ "$PAPA_ARCH" = amd64 ] || papa_fail "architecture mismatch: dpkg reports $raw but the kernel reports $machine." ;;
    aarch64|arm64) [ "$PAPA_ARCH" = arm64 ] || papa_fail "architecture mismatch: dpkg reports $raw but the kernel reports $machine." ;;
  esac
}

papa_verify_expected() {
  local expected_os="$1" expected_arch="${2:-auto}"
  [ "$PAPA_OS_KEY" = "$expected_os" ] || papa_fail "this script was generated for ${expected_os} but this server is ${PAPA_OS_NAME} (${PAPA_OS_KEY}). Select the matching operating system in PAPA NET and generate a new installation script. No changes were made."
  if [ "$expected_arch" != auto ] && [ "$PAPA_ARCH" != "$expected_arch" ]; then
    papa_fail "this script was generated for ${expected_arch} but this server architecture is ${PAPA_ARCH}. Generate a new script with the correct architecture. No changes were made."
  fi
}

papa_check_systemd() {
  command -v systemctl >/dev/null 2>&1 || papa_fail "systemd (systemctl) is required. Containers without systemd are not supported. No changes were made."
  [ -d /run/systemd/system ] || papa_fail "systemd is not the running init system. Containers without systemd are not supported. No changes were made."
}

papa_check_resources() {
  local mem=0 swap=0 disk=0
  if [ -r /proc/meminfo ]; then
    mem=$(awk '/^MemTotal:/{print $2}' /proc/meminfo)
    swap=$(awk '/^SwapTotal:/{print $2}' /proc/meminfo)
    mem=${mem:-0}
    swap=${swap:-0}
    if [ $((mem + swap)) -lt 131072 ]; then
      papa_fail "less than 128 MB of memory was detected. This is too small for the PAPA NET agent and protocol services. No changes were made."
    fi
    if [ $((mem + swap)) -lt 524288 ]; then
      papa_warn "limited memory detected ($(( (mem + swap) / 1024 )) MB). Installation will continue with reduced services only."
    fi
  fi
  if command -v df >/dev/null 2>&1; then
    disk=$(df -Pk / 2>/dev/null | awk 'NR==2{print $4}')
    disk=${disk:-0}
    case "$disk" in ''|*[!0-9]*) disk=0 ;; esac
    if [ "$disk" -gt 0 ] && [ "$disk" -lt 307200 ]; then
      papa_fail "less than 300 MB of free disk space is available on /. No changes were made."
    fi
    if [ "$disk" -gt 0 ] && [ "$disk" -lt 1024000 ]; then
      papa_warn "low free disk space ($((disk / 1024)) MB). At least 1 GB is recommended."
    fi
  fi
}

papa_apt_update() {
  papa_note "Refreshing APT package indexes."
  # APT output can contain private repository URLs.
  apt-get -q -o DPkg::Lock::Timeout=180 -o Dpkg::Use-Pty=0 update >/dev/null 2>&1 ||
    papa_fail "apt-get update failed (exit $?). Check network access, APT sources and package-manager locks. Run apt-get update locally for details, then rerun the installer."
}

papa_install_packages() {
  local pkg candidate missing=()
  [ "$#" -gt 0 ] || return 0
  papa_note "Checking package availability: $*."
  command -v apt-cache >/dev/null 2>&1 || papa_fail "apt-cache is required. Repair the system apt package and rerun the installer."
  for pkg in "$@"; do
    # Read to EOF so apt-cache can finish writing its version table under pipefail.
    candidate=$(LC_ALL=C apt-cache policy "$pkg" 2>/dev/null | awk '$1 == "Candidate:" && !found {print $2; found=1}') ||
      papa_fail "APT candidate lookup failed for $pkg (exit $?). Run LC_ALL=C apt-cache policy $pkg locally to diagnose the package cache, then rerun the installer."
    if [ -z "$candidate" ] || [ "$candidate" = "(none)" ]; then
      missing+=("$pkg")
    fi
  done
  if [ "${#missing[@]}" -gt 0 ]; then
    papa_fail "these packages are not available from the configured official repositories: ${missing[*]}. Enable the distribution repositories (for example Ubuntu universe for certbot) and retry. No packages were installed."
  fi
  papa_note "Installing required packages."
  DEBIAN_FRONTEND=noninteractive apt-get -qy -o DPkg::Lock::Timeout=180 -o Dpkg::Use-Pty=0 --no-install-recommends install "$@" >/dev/null 2>&1 ||
    papa_fail "apt-get install failed (exit $?). Check network access, disk space and package-manager locks. Review /var/log/apt/term.log locally, then rerun the installer."
}

papa_has_module() {
  local name="$1" rel f module
  [ -d "/sys/module/$name" ] && return 0
  rel="$(uname -r 2>/dev/null || true)"
  for f in "/lib/modules/$rel/modules.builtin" "/lib/modules/$rel/modules.builtin.modinfo"; do
    [ -r "$f" ] && grep -q "$name" "$f" && return 0
  done
  if command -v modinfo >/dev/null 2>&1 && modinfo "$name" >/dev/null 2>&1; then
    return 0
  fi
  if [ -d "/lib/modules/$rel/kernel" ]; then
    module=$(find "/lib/modules/$rel/kernel" -type f \( -name "${name}.ko" -o -name "${name}.ko.xz" -o -name "${name}.ko.zst" -o -name "${name}.ko.gz" \) -print -quit 2>/dev/null) &&
      [ -n "$module" ] && return 0
  fi
  return 1
}

papa_detect_firewall() {
  PAPA_FIREWALL=none
  PAPA_FIREWALL_DETAIL=""
  if command -v ufw >/dev/null 2>&1 && LC_ALL=C ufw status 2>/dev/null | grep '^Status: active' >/dev/null; then
    PAPA_FIREWALL=ufw
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    PAPA_FIREWALL=firewalld
  elif command -v iptables-save >/dev/null 2>&1 && iptables-save 2>/dev/null | grep '^-A ' >/dev/null; then
    PAPA_FIREWALL=iptables
  elif command -v iptables >/dev/null 2>&1 && iptables -S 2>/dev/null | grep '^-A ' >/dev/null; then
    PAPA_FIREWALL=iptables
  elif command -v nft >/dev/null 2>&1 && nft list ruleset 2>/dev/null | grep 'table ' >/dev/null; then
    PAPA_FIREWALL=nftables
  fi
}

papa_report_environment() {
  local cc_avail="" bbr=no fq=no wg=no nft=no virt=none uplinks="" count=0 compat=""
  compat="$(systemd-detect-virt 2>/dev/null || true)"
  [ -n "$compat" ] && [ "$compat" != none ] && virt="$compat"
  [ -r /proc/sys/net/ipv4/tcp_available_congestion_control ] && cc_avail=$(cat /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null || true)
  if [[ " $cc_avail " == *' bbr '* ]] || papa_has_module tcp_bbr; then bbr=yes; fi
  if [ -r /proc/sys/net/core/default_qdisc ] && [ "$(cat /proc/sys/net/core/default_qdisc 2>/dev/null)" = fq_codel ]; then fq=yes; fi
  if papa_has_module sch_fq_codel; then fq=yes; fi
  if papa_has_module wireguard; then wg=yes; fi
  if command -v nft >/dev/null 2>&1; then nft=yes; fi
  uplinks=$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="dev"){print $(i+1); break}}' | sort -u | tr '\n' ' ')
  count=$(printf '%s' "$uplinks" | wc -w)
  papa_detect_firewall
  echo "Detected operating system: $PAPA_OS_NAME ($PAPA_OS_KEY), kernel $(uname -r 2>/dev/null || echo unknown), architecture $PAPA_ARCH, virtualization $virt."
  echo "Local firewall: $PAPA_FIREWALL. Default IPv4 uplinks: ${uplinks:-none detected}."
  if [ "$count" -eq 0 ]; then
    papa_warn "no default IPv4 route detected. Network Performance and WireGuard need one unambiguous default IPv4 route."
  elif [ "$count" -gt 1 ]; then
    papa_warn "multiple default IPv4 routes detected. Network Performance and WireGuard require one unambiguous uplink."
  fi
  echo "Kernel capabilities: bbr=$bbr, fq_codel=$fq, wireguard=$wg, nftables-tool=$nft."
  if [ "${NEED_BBR:-0}" = 1 ] && [ "$bbr" != yes ]; then
    papa_warn "network performance requests BBR, but this kernel does not expose tcp_bbr. Existing network settings will be kept. PAPA NET will not replace the kernel."
  fi
  if [ "${NEED_FQ_CODEL:-0}" = 1 ] && [ "$fq" != yes ]; then
    papa_warn "network performance requests fq_codel, but the sch_fq_codel module was not found. Existing queue settings will be kept. PAPA NET will not replace the kernel or queueing setup."
  fi
  if [ "${NEED_WIREGUARD:-0}" = 1 ]; then
    if [ "$wg" != yes ]; then
      papa_warn "WireGuard was selected, but the kernel WireGuard module is not available. WireGuard will not work on this server. PAPA NET will not replace the kernel or install third-party modules. Other selected protocols continue."
    fi
    papa_warn "WireGuard uses UDP. Local listener support is checked, but external UDP reachability is not verified. Some free VPS providers block or restrict UDP."
  fi
  if [ "${NEED_HY:-0}" = 1 ]; then
    papa_warn "Hysteria2 uses UDP. Local listener support is checked, but external UDP reachability is not verified. Some free VPS providers block or restrict UDP."
  fi
  if [ "${NEED_CERTBOT:-0}" = 1 ]; then
    echo "TLS certificates: Certbot standalone needs public DNS for the configured hostname and inbound TCP port 80. Existing unrelated certificates are not changed."
  fi
  echo "Network addresses: PAPA NET does not require a public address on a local interface; NAT and cloud public IPs are supported."
}

papa_port_conflict() {
  local port="$1" protocol="$2" service="$3" flag=-ltnp binding pid
  if ! command -v ss >/dev/null 2>&1; then
    papa_warn "ss is not available yet; port $port/$protocol will be checked after iproute2 is installed."
    return 0
  fi
  [ "$protocol" != udp ] || flag=-lunp
  binding=$(ss "$flag" "sport = :$port" 2>/dev/null | tail -n +2 || true)
  if [ -n "$binding" ]; then
    pid=$(systemctl show -p MainPID --value "$service" 2>/dev/null || echo 0)
    if [ "$pid" = 0 ] || printf '%s\n' "$binding" | grep -v "pid=$pid," | grep . >/dev/null; then
      papa_fail "port $port/$protocol is already in use by another process. Stop that service or choose another port in PAPA NET, then retry. No changes were made."
    fi
  fi
}

papa_preflight_port() { papa_port_conflict "$@"; }

papa_open_port() {
  local port="$1" protocol="$2"
  case "${PAPA_FIREWALL:-none}" in
    ufw)
      LC_ALL=C ufw allow "$port/$protocol" comment 'PAPA NET' >/dev/null 2>&1 || papa_warn "could not add the UFW rule for $port/$protocol. Add it manually."
      ;;
    firewalld)
      firewall-cmd --permanent --add-port="$port/$protocol" >/dev/null 2>&1 || papa_warn "could not add the persistent firewalld rule for $port/$protocol."
      firewall-cmd --add-port="$port/$protocol" >/dev/null 2>&1 || papa_warn "could not add the runtime firewalld rule for $port/$protocol."
      ;;
    *)
      # Existing raw nftables/iptables rules are never flushed or replaced.
      return 0
      ;;
  esac
}

papa_ensure_port() {
  papa_port_conflict "$1" "$2" "$3"
  papa_open_port "$1" "$2"
}

papa_provision_cert() {
  local host="$1" dir="/etc/papa-net/tls/$1" name="papa-net-$1"
  if [ -s "$dir/fullchain.pem" ] && [ -s "$dir/privkey.pem" ]; then
    return 0
  fi
  papa_ensure_port 80 tcp papa-net-agent.service
  certbot certonly --standalone -n --agree-tos --register-unsafely-without-email \
    --preferred-challenges http-01 --cert-name "$name" -d "$host" || {
      echo "PAPA NET: could not issue a certificate for $host. Check DNS, inbound TCP port 80 and provider firewall rules." >&2
      return 1
    }
  install -d -m 0700 "$dir"
  ln -sfn "/etc/letsencrypt/live/$name/fullchain.pem" "$dir/fullchain.pem"
  ln -sfn "/etc/letsencrypt/live/$name/privkey.pem" "$dir/privkey.pem"
  systemctl enable --now certbot.timer >/dev/null 2>&1 || papa_warn "could not enable certbot.timer. Check certificate renewal manually."
}

papa_finish_summary() {
  case "${PAPA_FIREWALL:-none}" in
    ufw) echo "Local firewall: UFW is active. Required port rules were added for PAPA NET." ;;
    firewalld) echo "Local firewall: firewalld is active. Required port rules were added for PAPA NET." ;;
    iptables|nftables)
      echo "Local firewall: existing ${PAPA_FIREWALL} rules were detected. PAPA NET did not flush or replace them. Add inbound allow rules for: ${REQUIRED_PORTS:-none} using your persistent firewall configuration (for example netfilter-persistent on Oracle Cloud images)."
      ;;
    *) echo "Local firewall: no active UFW or firewalld was detected. PAPA NET did not install or enable a firewall. Add rules for: ${REQUIRED_PORTS:-none} if you use another local firewall." ;;
  esac
  echo "External firewall: cloud provider firewalls (Oracle VCN security lists, AWS security groups, Google Cloud VPC firewall rules, Azure NSGs and other provider panels) must independently allow inbound TCP/UDP for: ${REQUIRED_PORTS:-none}. PAPA NET cannot change provider rules."
  echo "External UDP reachability is not verified by this installer. If UDP is blocked by the provider or external firewall, Hysteria2 and WireGuard will not accept clients."
}

papa_check_certificate() {
  PYTHONPATH=/usr/local/lib/papa-net python3 - "$1" <<'PAPA_VERIFY_CERT'
import sys
from pathlib import Path
from metrics import certificate_days

try:
    if certificate_days(Path(sys.argv[1])) <= 0:
        raise ValueError("certificate has less than one full day remaining")
except Exception as exc:
    sys.exit(str(exc))
PAPA_VERIFY_CERT
}

papa_prepare_certificate() (
  local host="$1" ip="$2" dir="/etc/papa-net/tls/$1" name="papa-net-$1" live stage bindings
  live="/etc/letsencrypt/live/$name"
  papa_note "Checking certificate for $host."
  if [ -e "$dir" ] || [ -L "$dir" ]; then
    papa_check_certificate "$dir/fullchain.pem" ||
      papa_fail "$host: repair or replace the staged chain and key in $dir. Existing files were kept."
    return
  fi
  if [ ! -e "$live" ]; then
    if ! getent ahostsv4 "$host" | awk -v ip="$ip" '$1 == ip {found=1} END {exit !found}'; then
      papa_fail "$host does not resolve to $ip on this VPS. For proxied CDN DNS, use DNS validation and stage the resulting chain and key in $dir."
    fi
    command -v ss >/dev/null || papa_fail "$host: install iproute2 to verify TCP port 80 is free."
    bindings=$(ss -Hltn 'sport = :80') || papa_fail "$host: unable to inspect TCP port 80."
    [ -z "$bindings" ] ||
      papa_fail "$host: TCP port 80 is occupied. Use DNS validation or your webserver's ACME webroot."
    if ! command -v certbot >/dev/null; then
      [ "${PAPA_PREP_NO_INSTALL:-0}" != 1 ] ||
        papa_fail "$host: Certbot is missing. Install it during approved maintenance or stage a valid certificate; the approved draft will resume after verification."
      papa_detect_os
      papa_apt_update
      NEEDRESTART_MODE=l papa_install_packages certbot
    fi
    certbot -c /dev/null certonly --standalone -n --agree-tos --register-unsafely-without-email \
      --no-directory-hooks --preferred-challenges http-01 --cert-name "$name" -d "$host" ||
      papa_fail "$host: ACME issuance failed. Review Certbot output, public A/AAAA records, and inbound TCP 80 in the VPS and provider firewalls."
  fi
  install -d -m 0700 /etc/papa-net/tls
  stage=$(mktemp -d /etc/papa-net/tls/.prepare.XXXXXXXX)
  # Verify against the real hostname before publishing the directory.
  trap 'unlink "$stage/$host/fullchain.pem" 2>/dev/null || :; unlink "$stage/$host/privkey.pem" 2>/dev/null || :; rmdir "$stage/$host" "$stage" 2>/dev/null || :' EXIT
  mkdir "$stage/$host"
  ln -s "$live/fullchain.pem" "$stage/$host/fullchain.pem"
  ln -s "$live/privkey.pem" "$stage/$host/privkey.pem"
  papa_check_certificate "$stage/$host/fullchain.pem" ||
    papa_fail "$host: repair the chain and matching key in $live before retrying."
  mv -nT "$stage/$host" "$dir"
  papa_check_certificate "$dir/fullchain.pem" ||
    papa_fail "$host: a staged directory appeared during preparation. Inspect $dir and retry."
)

papa_prepare_certificate "$1" "$2"
PAPA_DEPLOYMENT_SH

  install -m 0644 "$work/deployment.py" "$work/prepare-deployment.sh" /usr/local/lib/papa-net/
  cat >/etc/systemd/system/papa-net-xray.service <<'PAPA_UNIT'
[Unit]
Description=PAPA NET Xray
After=network-online.target
[Service]
ExecStart=/usr/local/lib/papa-net/xray run -config /etc/papa-net/xray.json
Restart=on-failure
RestartSec=2
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
PAPA_UNIT
  cat >/etc/systemd/system/papa-net-hysteria.service <<'PAPA_UNIT'
[Unit]
Description=PAPA NET Hysteria
After=network-online.target
[Service]
ExecStart=/usr/local/lib/papa-net/hysteria server -c /etc/papa-net/hy.json
Restart=on-failure
RestartSec=2
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
PAPA_UNIT
  cat >/etc/systemd/system/papa-net-agent.service <<'PAPA_UNIT'
[Unit]
Description=PAPA NET provisioning and accounting agent
Wants=network-online.target
After=network-online.target
[Service]
ExecStart=/usr/bin/python3 /usr/local/lib/papa-net/agent.py
Restart=always
RestartSec=3
ProtectHome=yes
PrivateTmp=yes
UMask=0077
[Install]
WantedBy=multi-user.target
PAPA_UNIT
  systemctl daemon-reload
  cat >/etc/systemd/system/papa-net-update.service <<'PAPA_UPDATE'
[Unit]
Description=PAPA NET verified proxy update
After=network-online.target
[Service]
Type=oneshot
UMask=0077
ExecStart=/usr/bin/python3 /usr/local/lib/papa-net/update.py --apply
PAPA_UPDATE
  cat >/etc/systemd/system/papa-net-update.timer <<'PAPA_TIMER'
[Unit]
Description=PAPA NET staged daily updates
[Timer]
OnCalendar=*-*-* 03:00:00
RandomizedDelaySec=6h
Persistent=true
[Install]
WantedBy=timers.target
PAPA_TIMER
  systemctl daemon-reload

  papa_note "Enrolling the VPS with PAPA NET."
  python3 /usr/local/lib/papa-net/agent.py enroll >/dev/null 2>&1 <<< '{"origin":"https://papa-net.pnetforfun.workers.dev","id":"f77b6374-bd8e-4aa1-8d23-b48e2ebc06fb","generation":1,"token":"bN5oG61y1_KIf-L0weqTkUztMwJYx7JWasCXuuIcWZ4"}' ||
    papa_fail "agent enrollment failed (exit $?). Check HTTPS connectivity to PAPA NET and verify that the VPS and installation script belong to the same current enrollment."
# No existing service is restarted. The timer only writes settings for explicit deployments.
cat >/etc/systemd/system/papa-net-performance.service <<'PAPA_NET_PERF_UNIT'
[Unit]
Description=PAPA NET network policy and diagnostics
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
UMask=0077
ExecStart=/usr/bin/flock -w 20 /run/lock/papa-net-performance.lock /usr/bin/python3 /usr/local/lib/papa-net/performance.py
PrivateTmp=yes
ProtectHome=yes
NoNewPrivileges=yes
TimeoutStartSec=90
PAPA_NET_PERF_UNIT
cat >/etc/systemd/system/papa-net-performance.timer <<'PAPA_NET_PERF_TIMER'
[Unit]
Description=Synchronize PAPA NET network performance
[Timer]
OnBootSec=15s
OnUnitInactiveSec=120s
AccuracySec=5s
[Install]
WantedBy=timers.target
PAPA_NET_PERF_TIMER
systemctl daemon-reload
systemctl enable --now papa-net-performance.timer

  papa_note "Starting the agent and waiting for its configuration."
  systemctl enable papa-net-agent.service
  systemctl restart papa-net-agent.service
  for ((attempt=0; attempt<60; attempt++)); do
    if systemctl is-active --quiet papa-net-agent.service && python3 -c \
      'import json; d=json.load(open("/var/lib/papa-net/state.json")); assert d.get("version") and d.get("version")==d.get("desired_version")' 2>/dev/null; then
      papa_finish_summary
      echo 'PAPA NET enrollment and configuration are ready.'
      exit 0
    fi
    sleep 2
  done
  echo 'PAPA NET is still retrying. Check journalctl -u papa-net-agent.service for details.' >&2
  exit 1
)
