#!/usr/bin/env bash
################################################################################
# Kali Linux setup and update script (Blue Team, Red Team, OSINT/CTI)
#
#   sudo ./kali-setup.sh              menu (or --setup when there is no terminal)
#   sudo ./kali-setup.sh --check      report on update health, change no packages
#   sudo ./kali-setup.sh --repair     undo damage left by older versions
#   sudo ./kali-setup.sh --update     repair, then safely upgrade Kali
#   sudo ./kali-setup.sh --setup      update, then install tools and settings
#   sudo ./kali-setup.sh --extras     clone the extra Git repositories
#   sudo ./kali-setup.sh --all        setup and extras
#
#   Add --reboot to restart at the end if nothing failed.
#   Add --force  to allow an upgrade that the safety checks would refuse.
#
# Rules that keep Kali updatable. Please keep them when you edit this file:
#   1. Prefer Kali's own packages, so "apt full-upgrade" maintains them.
#   2. Never "dpkg -i" and never install a .deb built for another release.
#   3. Simulate first. Installing a tool must never remove another package.
#   4. Put settings in *.d drop-in files. Do not edit files a package owns.
#   5. One failed tool is reported at the end. It never stops the script.
################################################################################

set -uo pipefail     # no "set -e" on purpose, see rule 5
umask 022

# --- Settings. Override like this: sudo TIMEZONE=UTC ./kali-setup.sh --setup ---
TIMEZONE=${TIMEZONE:-America/Los_Angeles}
DISABLE_IPV6=${DISABLE_IPV6:-yes}
NET_OPTIMIZER=${NET_OPTIMIZER:-yes}
NOPASSWD_SUDO=${NOPASSWD_SUDO:-yes}
ROOT_SSH=${ROOT_SSH:-yes}
AUTOLOGIN=${AUTOLOGIN:-yes}
NMAP_BROWSER_UA=${NMAP_BROWSER_UA:-yes}
INSTALL_APPS=${INSTALL_APPS:-yes}         # Chrome, Zoom, Discord, Slack, Claude...
INSTALL_WKHTMLTOX=${INSTALL_WKHTMLTOX:-no} # abandoned upstream, Debian 12 build
MIN_FREE_MB=${MIN_FREE_MB:-8000}          # free space on / needed to upgrade

LOG_FILE=/var/log/kali-setup.log
WORK_DIR=/var/cache/kali-setup
KALI_KEY_FPR=827C8569F2518CC677FECA1AED65462EC8D5E4C5
CLAUDE_KEY_FPR=31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE
SRC_DIR=/etc/apt/sources.list.d

# An upgrade that would remove one of these is refused.
PROTECTED='^(kali-linux-(core|default|headless|large|everything)|kali-desktop-[a-z0-9]+|kali-archive-keyring|kali-defaults(-desktop)?|linux-image-(amd64|arm64)|apt|dpkg|bash|zsh|sudo|libc6|systemd|network-manager|lightdm|xserver-xorg|xfce4|openssh-server|python3|grub-(pc|efi-amd64|efi-arm64))$'

PACKAGES=(
  # build and languages
  build-essential cmake gcc git golang-go mono-devel npm pipx python3-dev
  python3-pip virtualenv shellcheck libffi-dev libkrb5-dev libssl-dev
  libxml2-dev libxslt1-dev zlib1g-dev
  # python modules
  python3-bottle python3-cryptography python3-dbus python3-distutils-extra
  python3-docxtpl python3-matplotlib python3-mysqldb python3-notify2
  python3-openssl python3-pil python3-psycopg2 python3-py2neo
  python3-pyinstaller python3-pymongo python3-sqlalchemy python3-tinydb
  # security tools
  assetfinder bloodhound cewl cmseek cupp driftnet dsniff feroxbuster gobuster
  gospider gowitness hcxdumptool hcxtools hostapd httpx-toolkit katana
  mcp-kali-server metagoofil ncat ndiff neo4j netexec nuclei obfs4proxy sublist3r
  torbrowser-launcher websploit
  # desktop
  baobab freefilesync gedit gimp ibus libreoffice nautilus shotwell vlc
  xfce4-weather-plugin libxcb-cursor0 libxcb-xtest0 libfuse2t64 libc++1
  # network, files, services
  at awscli cifs-utils colorized-logs cups curl dnsmasq docker-compose
  docker.io ffmpeg graphviz imagemagick ipcalc jq libapache2-mod-php
  libmbim-utils mailutils mpack nfs-common nload openresolv openssl pandoc
  php-xml plocate printer-driver-escpr screenfetch sendmail speedtest-cli
  system-config-printer tesseract-ocr w3m wget xsltproc xutils-dev yt-dlp
)

EXTRA_REPOS=(
  "https://github.com/Wh04m1001/DFSCoerce DFSCoerce"
  "https://github.com/infosecn1nja/MaliciousMacroMSBuild MaliciousMacroMSBuild"
  "https://github.com/TheRook/subbrute subbrute"
  "https://github.com/aryanguenthner/BridgeKeeper BridgeKeeper"
  "https://github.com/sense-of-security/ADRecon ADRecon"
  "https://github.com/cddmp/enum4linux-ng enum4linux-ng"
  "https://github.com/danielmiessler/SecLists SecLists"
  "https://github.com/meirwah/awesome-incident-response awesome-incident-response"
  "https://github.com/fuzzdb-project/fuzzdb fuzzdb"
  "https://github.com/swisskyrepo/PayloadsAllTheThings PayloadsAllTheThings"
  "https://github.com/s0md3v/AwesomeXSS AwesomeXSS"
  "https://github.com/payloadbox/xss-payload-list xss-payload-list"
  "https://github.com/foospidy/payloads payloads-foospidy"
  "https://github.com/joaomatosf/jexboss jexboss"
  "https://github.com/laramies/theHarvester theHarvester"
  "https://github.com/OWASP/CheatSheetSeries OWASP-CheatSheet"
  "https://github.com/projectzeroindia/CVE-2019-11510 Pulse-Exploit"
  "https://github.com/dxa4481/truffleHog truffleHog"
  "https://github.com/awslabs/git-secrets git-secrets"
  "https://github.com/zricethezav/gitleaks gitleaks"
  "https://github.com/s0md3v/Breacher Breacher"
  "https://github.com/sundowndev/PhoneInfoga PhoneInfoga"
  "https://github.com/bitsadmin/wesng wesng"
  "https://github.com/byt3bl33d3r/SprayingToolkit SprayingToolkit"
)

# --- Output -------------------------------------------------------------------
WARNINGS=(); FAILURES=()
step() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
ok()   { printf '\033[32m[ok]\033[0m %s\n' "$*"; }
info() { printf '     %s\n' "$*"; }
warn() { printf '\033[33m[warn]\033[0m %s\n' "$*"; WARNINGS+=("$*"); }
fail() { printf '\033[31m[fail]\033[0m %s\n' "$*"; FAILURES+=("$*"); }

# --- Helpers ------------------------------------------------------------------
FORCE=no
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none

# Wait for other apt processes, retry downloads, keep your edited config files.
apt_get() {
  apt-get -o DPkg::Lock::Timeout=600 -o Acquire::Retries=3 \
    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@"
}

is_installed() {
  [[ $(dpkg-query -W -f '${db:Status-Status}' "$1" 2>/dev/null) == installed ]]
}

as_user() {
  runuser -u "$TARGET_USER" -- env HOME="$TARGET_HOME" USER="$TARGET_USER" \
    GOPATH="$TARGET_HOME/go" PATH="$TARGET_HOME/.local/bin:$PATH" "$@"
}

download() {   # download URL FILE
  curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 \
    --connect-timeout 15 -o "$2" "$1"
}

key_has_fpr() { # key_has_fpr FILE FINGERPRINT
  gpg --batch --show-keys --with-colons "$1" 2>/dev/null |
    awk -F: -v want="$2" '$1=="fpr" && $10==want {f=1} END {exit !f}'
}

# Write stdin to FILE only when the content differs.
write_file() { # write_file FILE MODE
  local tmp; tmp=$(mktemp) || return 1
  cat >"$tmp"
  if ! cmp -s "$tmp" "$1"; then install -D -m "$2" "$tmp" "$1" || { rm -f "$tmp"; return 1; }; fi
  rm -f "$tmp"
}

# Run an apt action only if its simulation succeeds and removes nothing vital.
apt_guarded() { # apt_guarded DESCRIPTION APT-ARGS...
  local what=$1 sim removed vital; shift
  if ! sim=$(LC_ALL=C apt_get -s "$@" 2>&1); then
    printf '%s\n' "$sim" | tail -n 15
    fail "$what: apt cannot find a consistent solution, nothing was changed"
    return 1
  fi
  removed=$(awk '$1=="Remv"{print $2}' <<<"$sim")
  vital=$(grep -E "$PROTECTED" <<<"$removed" | paste -sd' ')
  if [[ -n $vital && $FORCE != yes ]]; then
    fail "$what: refused because it would remove: $vital. Wait a day and retry (Kali rolling can be mid-transition), or use --force"
    return 1
  fi
  if [[ -n $removed ]]; then info "$what will remove: $(paste -sd' ' <<<"$removed")"; fi
  apt_get -y "$@" || { fail "$what: apt reported an error, see $LOG_FILE"; return 1; }
}

# --- APT sources ----------------------------------------------------------------
source_files() { find /etc/apt/sources.list "$SRC_DIR" -maxdepth 1 -type f \
  \( -name '*.list' -o -name '*.sources' \) 2>/dev/null; }

active_lines() { sed -E '/^[[:space:]]*#/d' "$@" 2>/dev/null; }

is_kali_source() { grep -Eq 'kali-(rolling|last-snapshot)' <<<"$(active_lines "$1")"; }

ensure_kali_source() {
  local f
  while read -r f; do is_kali_source "$f" && { ok "Kali repository configured in $f"; return 0; }; done < <(source_files)
  warn "No Kali repository was configured, so I added $SRC_DIR/kali.sources"
  write_file "$SRC_DIR/kali.sources" 0644 <<'EOF'
Types: deb
URIs: http://http.kali.org/kali/
Suites: kali-rolling
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/kali-archive-keyring.gpg
EOF
}

# Kali replaced its signing key in April 2025. Without the new one apt stops.
ensure_kali_key() {
  local ring=/usr/share/keyrings/kali-archive-keyring.gpg tmp
  command -v gpg >/dev/null || return 0
  key_has_fpr "$ring" "$KALI_KEY_FPR" && { ok "Kali signing key is current"; return 0; }
  info "Fetching the current Kali signing key"
  tmp=$(mktemp)
  if download https://archive.kali.org/archive-keyring.gpg "$tmp" && key_has_fpr "$tmp" "$KALI_KEY_FPR"; then
    cat "$tmp" >"$ring" && chmod 0644 "$ring" && ok "Kali signing key replaced"
  else
    fail "Could not fetch a Kali signing key with the expected fingerprint"
  fi
  rm -f "$tmp"
}

# Debian or Ubuntu repositories mixed into Kali are a classic cause of breakage.
foreign_sources() {
  local f
  while read -r f; do
    if grep -Eq '(deb|ftp[a-z0-9.]*|security)\.debian\.org|archive\.ubuntu\.com|ppa\.launchpad' <<<"$(active_lines "$f")"; then echo "$f"; fi
  done < <(source_files)
}

test_source() { # refresh one source file on its own, in a scratch directory
  local lists rc
  lists=$(mktemp -d) && chmod 755 "$lists" && mkdir "$lists/partial"
  LC_ALL=C apt-get update --error-on=any -o Acquire::Retries=2 \
    -o Dir::Etc::sourcelist="$1" -o Dir::Etc::sourceparts=/dev/null \
    -o Dir::State::lists="$lists" -o APT::Update::Post-Invoke-Success::= </dev/null 2>&1
  rc=$?
  rm -rf "$lists"
  return $rc
}

# Refresh package lists. A third-party repository that is permanently broken
# (bad signature, gone) is renamed to *.disabled so it cannot block Kali.
apt_update() {
  local f out kali_ok=no
  step "Refreshing package lists"
  if apt_get update --error-on=any; then ok "All repositories refreshed"; return 0; fi
  while read -r f; do
    if out=$(test_source "$f"); then
      is_kali_source "$f" && kali_ok=yes
    elif is_kali_source "$f"; then
      printf '%s\n' "$out" | grep -E '^[EW]:' | head -n 5
    elif [[ $f != /etc/apt/sources.list ]] &&
         grep -Eq 'NO_PUBKEY|not signed|Sub-process .*(sqv|gpgv)|signature|does not have a Release file|404 |410 ' <<<"$out"; then
      mv "$f" "$f.disabled" &&
        warn "Disabled broken repository $f (rename $f.disabled back to restore it): $(grep -m1 '^[EW]:' <<<"$out")"
    else
      warn "Repository in $f is not reachable right now"
    fi
  done < <(source_files)
  if [[ $kali_ok != yes ]]; then
    fail "The Kali repository cannot be refreshed. Check network, DNS and clock. No packages will be changed"
    return 1
  fi
  apt_get update || true
  ok "Kali package lists are current"
}

# --- Repair -------------------------------------------------------------------
repair() {
  local f home left
  step "Repairing the package system"
  mkdir -p "$WORK_DIR"
  dpkg --configure -a --force-confdef --force-confold || warn "Some packages could not be configured yet"
  ensure_kali_source
  ensure_kali_key

  # The older script trusted Oracle's key for every repository on the system.
  if [[ -e /etc/apt/trusted.gpg.d/oracle_vbox_2016.asc ]]; then
    rm -f /etc/apt/trusted.gpg.d/oracle_vbox_2016.asc
    ok "Removed the system-wide Oracle key (Kali ships its own VirtualBox)"
  fi

  # The older script put a 2021 Compose plugin in front of Kali's version.
  for home in /root "$TARGET_HOME"; do
    f=$home/.docker/cli-plugins/docker-compose
    if [[ -f $f ]] && grep -aqF 'v2.0.1' "$f"; then
      rm -f "$f"; ok "Removed outdated Docker Compose 2.0.1 from $home"
    fi
  done

  if ! apt-get check >/dev/null 2>&1; then
    apt_guarded "Fixing broken dependencies" --fix-broken install || true
  fi

  # Debian 12 library that the older script forced in. Kali does not ship it.
  if is_installed libvpx7; then
    left=$(LC_ALL=C apt_get -s remove libvpx7 2>/dev/null | awk '$1=="Remv"{print $2}' | paste -sd' ')
    if [[ $left == libvpx7 ]]; then
      apt_get -y remove libvpx7 >/dev/null && ok "Removed Debian 12 leftover libvpx7"
    else
      warn "libvpx7 from Debian 12 is still needed by: $left"
    fi
  fi
}

# --- Health report --------------------------------------------------------------
check_health() {
  local held obsolete sim foreign
  step "Checking update health"
  if [[ -z $(dpkg --audit) ]]; then ok "No half-installed packages"; else fail "dpkg reports half-installed packages, run --repair"; fi
  if apt-get check >/dev/null 2>&1; then ok "Dependencies are consistent"; else fail "Broken dependencies, run --repair"; fi
  held=$(apt-mark showhold | paste -sd' ')
  [[ -z $held ]] || warn "Held packages can block upgrades: $held (release with: sudo apt-mark unhold NAME)"
  foreign=$(foreign_sources | paste -sd' ')
  [[ -z $foreign ]] || warn "Debian or Ubuntu repositories are mixed into Kali: $foreign"
  obsolete=$(apt list '?obsolete' 2>/dev/null | awk -F/ 'NR>1{print $1}' | paste -sd' ')
  [[ -z $obsolete ]] || info "Not in any repository, so apt never updates them: $obsolete"
  if sim=$(LC_ALL=C apt_get -s full-upgrade 2>&1); then
    ok "Next upgrade is solvable: $(grep -E '^[0-9]+ (upgraded|newly)|^  Upgrading:|Summary' <<<"$sim" | tail -n1)"
  else
    fail "The next full-upgrade cannot be resolved"
  fi
}

# --- Update -------------------------------------------------------------------
free_mb() { df -Pm "$1" | awk 'NR==2{print $4}'; }

update_kali() {
  local foreign
  step "Upgrading Kali"
  foreign=$(foreign_sources | paste -sd' ')
  if [[ -n $foreign && $FORCE != yes ]]; then
    fail "Upgrade refused: remove the Debian or Ubuntu repositories in $foreign first, or use --force"; return 1
  fi
  if (( $(free_mb /) < MIN_FREE_MB )); then
    apt-get clean
    if (( $(free_mb /) < MIN_FREE_MB )); then
      fail "Upgrade refused: only $(free_mb /) MB free on /, need $MIN_FREE_MB"; return 1
    fi
  fi
  if mountpoint -q /boot && (( $(free_mb /boot) < 200 )); then
    apt_guarded "Clearing old kernels" autoremove || true
    (( $(free_mb /boot) >= 200 )) || { fail "Upgrade refused: /boot has under 200 MB free"; return 1; }
  fi
  # DKMS drivers (VirtualBox, Wi-Fi) need headers for each new kernel. The
  # meta package follows the kernel. linux-headers-$(uname -r) does not.
  if is_installed dkms && ! is_installed "linux-headers-$ARCH"; then
    apt_guarded "Installing kernel headers" install --no-remove "linux-headers-$ARCH" || true
  fi
  apt_guarded "Full upgrade" full-upgrade || return 1
  apt_guarded "Removing unused packages" autoremove || true
  ok "Kali is up to date"
}

# --- Packages -------------------------------------------------------------------
install_packages() {
  local pkg cand todo=() missing=()
  step "Installing Kali packages"
  for pkg in "$@"; do
    is_installed "$pkg" && continue
    cand=$(LC_ALL=C apt-cache policy "$pkg" | awk '/Candidate:/{print $2}')
    if [[ -z $cand || $cand == '(none)' ]]; then missing+=("$pkg"); else todo+=("$pkg"); fi
  done
  (( ${#missing[@]} == 0 )) || warn "Not in Kali right now, skipped: ${missing[*]}"
  (( ${#todo[@]} )) || { ok "All available packages are already installed"; return 0; }
  info "Installing ${#todo[@]} packages"
  # One transaction is much faster. If it cannot resolve, go one by one.
  if apt_get -s install --no-remove "${todo[@]}" >/dev/null 2>&1 &&
     apt_get -y install --no-remove "${todo[@]}"; then
    ok "Installed ${#todo[@]} packages"; return 0
  fi
  info "Batch install did not work, trying packages one at a time"
  for pkg in "${todo[@]}"; do
    is_installed "$pkg" && continue
    if apt_get -s install --no-remove "$pkg" >/dev/null 2>&1 && apt_get -y install --no-remove "$pkg"; then
      ok "$pkg"
    else
      warn "Skipped $pkg: it fails to install or conflicts with something you have"
    fi
  done
}

# Install a vendor .deb through apt, and only if it fits this system.
install_deb() { # install_deb PACKAGE URL
  local pkg=$1 file="$WORK_DIR/$1.deb"
  is_installed "$pkg" && { ok "$pkg is already installed"; return 0; }
  [[ -n $2 ]] || { warn "$pkg: could not find a download link"; return 1; }
  info "Downloading $pkg"
  if ! download "$2" "$file" || [[ $(dpkg-deb -f "$file" Package 2>/dev/null) != "$pkg" ]]; then
    rm -f "$file"; warn "$pkg: download failed or was not the expected package"; return 1
  fi
  if apt_get -s install --no-remove "$file" >/dev/null 2>&1 && apt_get -y install --no-remove "$file"; then
    ok "Installed $pkg"
  else
    warn "$pkg does not fit the current Kali release, skipped"
  fi
  rm -f "$file"
}

install_claude_desktop() {
  local ring=/usr/share/keyrings/claude-desktop-archive-keyring.asc tmp
  if ! key_has_fpr "$ring" "$CLAUDE_KEY_FPR"; then
    tmp=$(mktemp)
    if download https://downloads.claude.ai/claude-desktop/key.asc "$tmp" && key_has_fpr "$tmp" "$CLAUDE_KEY_FPR"; then
      install -m 0644 "$tmp" "$ring"; rm -f "$tmp"
    else
      rm -f "$tmp"; warn "Claude Desktop: signing key could not be verified, skipped"; return 1
    fi
  fi
  write_file "$SRC_DIR/claude-desktop.list" 0644 <<EOF
deb [arch=amd64,arm64 signed-by=$ring] https://downloads.claude.ai/claude-desktop/apt/stable stable main
EOF
  apt_get update >/dev/null 2>&1
  install_packages claude-desktop
}

# Add the Kali MCP server without touching the rest of an existing config.
configure_mcp() {
  local dir="$TARGET_HOME/.config/Claude" cfg tmp
  cfg=$dir/claude_desktop_config.json
  as_user mkdir -p "$dir"
  [[ -s $cfg ]] || echo '{}' | as_user tee "$cfg" >/dev/null
  # Keep a working entry. Replace one that points at a file that is not there.
  if jq -e '.mcpServers.kali_mcp' "$cfg" >/dev/null 2>&1 &&
     { [[ -f /opt/MCP-Kali-Server/mcp_server.py ]] || ! grep -q '/opt/MCP-Kali-Server' "$cfg"; }; then ok "Kali MCP server already configured"; return 0; fi
  tmp=$(mktemp)
  if jq '.mcpServers.kali_mcp = {command:"mcp-server", args:["--server","http://localhost:5000/"]}' "$cfg" >"$tmp"; then
    cp -p "$cfg" "$cfg.bak"
    as_user tee "$cfg" <"$tmp" >/dev/null && ok "Kali MCP server added to Claude Desktop (start it with: sudo systemctl start kali-server-mcp)"
  else
    warn "$cfg is not valid JSON, left unchanged"
  fi
  rm -f "$tmp"
}

install_apps() {
  local slack_url
  step "Installing desktop apps"
  if [[ $ARCH == amd64 ]]; then
    install_deb google-chrome-stable https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb
    install_deb zoom https://zoom.us/client/latest/zoom_amd64.deb
    install_deb discord 'https://discord.com/api/download?platform=linux&format=deb'
    if ! is_installed slack-desktop; then
      slack_url=$(curl -fsSL --max-time 30 'https://slack.com/downloads/instructions/linux?build=deb&ddl=1' 2>/dev/null |
        grep -oE 'https://downloads\.slack-edge\.com/[^"<> ]+amd64\.deb' | head -n1)
      install_deb slack-desktop "$slack_url"
    fi
    install_deb nrich https://gitlab.com/api/v4/projects/33695681/packages/generic/nrich/latest/nrich_latest_x86_64.deb
    [[ $INSTALL_WKHTMLTOX != yes ]] ||
      install_deb wkhtmltox https://github.com/wkhtmltopdf/packaging/releases/download/0.12.6.1-3/wkhtmltox_0.12.6.1-3.bookworm_amd64.deb
  fi
  install_deb cloudflared "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-$ARCH.deb"
  install_claude_desktop && configure_mcp

  if [[ ! -d /opt/Postman && $ARCH == amd64 ]]; then
    if download https://dl.pstmn.io/download/latest/linux64 "$WORK_DIR/postman.tgz" && tar -xzf "$WORK_DIR/postman.tgz" -C /opt; then
      ok "Installed Postman"
    else
      warn "Postman: download failed"
    fi
    rm -f "$WORK_DIR/postman.tgz"
  fi
  [[ ! -x /opt/Postman/Postman ]] || command -v postman >/dev/null || ln -s /opt/Postman/Postman /usr/local/bin/postman
}

install_user_tools() {
  step "Installing user tools for $TARGET_USER"
  if as_user sh -c 'command -v updog' >/dev/null; then ok "updog is already installed"
  elif as_user pipx install updog; then ok "Installed updog"
  else warn "updog: pipx install failed"; fi

  if [[ -x $TARGET_HOME/go/bin/uncover ]]; then ok "uncover is already installed"
  elif as_user go install github.com/projectdiscovery/uncover/cmd/uncover@latest; then ok "Installed uncover"
  else warn "uncover: go install failed"; fi

  # Other scripts in this repository look for gowitness here.
  if [[ -d /opt/365 && ! -e /opt/365/gowitness ]] && command -v gowitness >/dev/null; then
    ln -s "$(command -v gowitness)" /opt/365/gowitness
  fi
}

install_virtualbox() {
  step "VirtualBox"
  if systemd-detect-virt -q; then
    ok "This is a virtual machine ($(systemd-detect-virt)), VirtualBox is not needed"; return 0
  fi
  install_packages "linux-headers-$ARCH" virtualbox virtualbox-dkms virtualbox-qt
  ! getent group vboxusers >/dev/null || usermod -aG vboxusers "$TARGET_USER"
}

# --- Settings -------------------------------------------------------------------
configure_system() {
  local tmp
  step "Applying system settings"
  if ! { timedatectl set-timezone "$TIMEZONE" && timedatectl set-ntp true; }; then warn "Could not set timezone or time sync"; fi
  if [[ -f /etc/locale.gen ]]; then
    sed -i 's/^# *\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen
    { locale-gen && update-locale LANG=en_US.UTF-8 LC_TIME=en_US.UTF-8; } >/dev/null || warn "Could not set the locale"
  fi

  if [[ $DISABLE_IPV6 == yes ]]; then
    # Loopback keeps IPv6, because some local services bind to ::1.
    write_file /etc/sysctl.d/99-disable-ipv6.conf 0644 <<'EOF'
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.ipv6.conf.lo.disable_ipv6 = 0
EOF
    sysctl -q -p /etc/sysctl.d/99-disable-ipv6.conf || warn "IPv6 setting applies after a reboot"
  fi
  if [[ $NET_OPTIMIZER == yes && -f /opt/365/kali-internet-optimizer.sh && ! -f /etc/sysctl.d/99-network-optimization.conf ]]; then
    bash /opt/365/kali-internet-optimizer.sh >/dev/null 2>&1 || warn "The internet optimizer reported an error"
  fi

  if [[ $NOPASSWD_SUDO == yes ]]; then
    tmp=$(mktemp); echo "$TARGET_USER ALL=(ALL) NOPASSWD:ALL" >"$tmp"
    if visudo -cqf "$tmp"; then install -m 0440 "$tmp" "/etc/sudoers.d/$TARGET_USER"; else warn "sudoers entry was not valid"; fi
    rm -f "$tmp"
  fi

  if [[ -d /etc/ssh ]]; then
    [[ $ROOT_SSH != yes ]] || echo 'PermitRootLogin yes' | write_file /etc/ssh/sshd_config.d/50-kali-setup.conf 0644
    if sshd -t; then systemctl enable ssh >/dev/null 2>&1; systemctl restart ssh || warn "ssh did not restart"
    else rm -f /etc/ssh/sshd_config.d/50-kali-setup.conf; warn "ssh rejected the new setting, removed it"; fi
  fi

  if [[ $AUTOLOGIN == yes && -d /etc/lightdm ]]; then
    write_file /etc/lightdm/lightdm.conf.d/50-kali-setup.conf 0644 <<EOF
[Seat:*]
autologin-user=$TARGET_USER
autologin-user-timeout=0
EOF
    groupadd -rf autologin && usermod -aG autologin "$TARGET_USER"
  fi

  write_file /etc/xdg/autostart/kali-setup-no-blanking.desktop 0644 <<'EOF'
[Desktop Entry]
Type=Application
Name=Disable screen blanking
Exec=sh -c "xset s off; xset s noblank; xset -dpms"
NoDisplay=true
EOF

  if is_installed docker.io; then
    systemctl disable --now docker.socket docker.service >/dev/null 2>&1
    ! ip link show docker0 >/dev/null 2>&1 || ip link delete docker0
    ok "Docker is installed but off at boot (start with: sudo systemctl start docker)"
  fi
}

# Keep our lines between markers so a rerun replaces them instead of adding more.
configure_shell() {
  local rc
  step "Updating shell profiles"
  for rc in "$TARGET_HOME/.zshrc" "$TARGET_HOME/.bashrc"; do
    [[ -f $rc ]] || continue
    sed -i '/^# >>> kali-setup >>>$/,/^# <<< kali-setup <<<$/d' "$rc"
    cat >>"$rc" <<'EOF'
# >>> kali-setup >>>
export GOPATH="$HOME/go"
export PATH="$HOME/.local/bin:$PATH:$GOPATH/bin"
export LANG=en_US.UTF-8 LC_TIME=en_US.UTF-8
hostname -I
# <<< kali-setup <<<
EOF
    ok "$rc"
  done
}

configure_nmap() {
  local lua=/usr/share/nmap/nselib/http.lua dir="$TARGET_HOME/Desktop/testing/nmapscans" tmp
  local ua='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36'
  step "Configuring Nmap"
  as_user mkdir -p "$dir"
  [[ -s $dir/nmap-bootstrap.xsl ]] ||
    as_user curl -fsSL --retry 3 -o "$dir/nmap-bootstrap.xsl" \
      https://raw.githubusercontent.com/aryanguenthner/nmap-bootstrap-xsl/stable/nmap-bootstrap.xsl ||
    warn "Could not download nmap-bootstrap.xsl"
  [[ $NMAP_BROWSER_UA == yes && -f $lua ]] || return 0
  # Match the setting by name. Its line number moves between Nmap versions, and
  # the older script overwrote line 160 whatever it held. Nmap upgrades restore
  # the original file, so --update and --setup apply this again.
  tmp=$(mktemp)
  sed -E "s|^(local )?USER_AGENT = stdnse\.get_script_args\(.http\.useragent.\) or .*|USER_AGENT = stdnse.get_script_args('http.useragent') or \"$ua\"|" "$lua" >"$tmp"
  if [[ $(grep -cF "$ua" "$tmp") == 1 ]]; then
    cmp -s "$tmp" "$lua" || cat "$tmp" >"$lua"
    ok "Nmap uses a browser user agent"
  else
    warn "Nmap changed its http.lua, user agent left at the default"
  fi
  rm -f "$tmp"
}

system_info() {
  local geo
  step "System information"
  [[ ! -d $TARGET_HOME/Desktop ]] || dmidecode -s bios-version 2>/dev/null | as_user tee "$TARGET_HOME/Desktop/bios-information.txt"
  geo=$(curl -fsS --max-time 8 https://ipinfo.io/json 2>/dev/null) || geo='{}'
  jq -r '"Public IP: \(.ip // "unavailable")\nLocation:  \(.city // "?"), \(.region // "?"), \(.country // "?")"' <<<"$geo" 2>/dev/null
  echo "Local IP:  $(hostname -I 2>/dev/null | awk '{print $1}')"
  echo "Subnet:    $(ip -4 route show scope link 2>/dev/null | awk '$1!="169.254.0.0/16"{print $1; exit}')"
}

install_extras() {
  local entry url dir
  step "Extra Git repositories in /opt"
  command -v git >/dev/null || { fail "git is not installed, run --setup first"; return 1; }
  for entry in "${EXTRA_REPOS[@]}"; do
    read -r url dir <<<"$entry"
    if [[ -d /opt/$dir/.git ]]; then
      if git -C "/opt/$dir" pull -q --ff-only; then ok "$dir updated"; else warn "$dir: could not update"; fi
    elif GIT_TERMINAL_PROMPT=0 git clone -q --depth 1 "$url" "/opt/$dir"; then ok "$dir cloned"
    else warn "$dir: could not clone $url"; fi
  done
}

# --- Main ---------------------------------------------------------------------
summary() {
  step "Summary"
  local m
  for m in ${WARNINGS[@]+"${WARNINGS[@]}"}; do printf '\033[33m[warn]\033[0m %s\n' "$m"; done
  for m in ${FAILURES[@]+"${FAILURES[@]}"}; do printf '\033[31m[fail]\033[0m %s\n' "$m"; done
  (( ${#FAILURES[@]} )) || ok "Finished with ${#WARNINGS[@]} warnings"
  info "Full log: $LOG_FILE"
  [[ ! -e /var/run/reboot-required ]] || info "A reboot is needed to finish the update"
}

usage() { sed -n '3,16s/^# \{0,1\}//p' "$0"; }

main() {
  local mode='' reboot=no arg choice
  for arg in "$@"; do
    case $arg in
      --check|--repair|--update|--setup|--extras|--all) mode=${arg#--} ;;
      --reboot) reboot=yes ;;
      --force) FORCE=yes ;;
      -h|--help) usage; return 0 ;;
      *) echo "Unknown option: $arg" >&2; usage; return 2 ;;
    esac
  done
  if (( EUID != 0 )); then exec sudo -- bash "$0" "$@"; fi
  if ! grep -q '^ID=kali' /etc/os-release; then echo "This script is only for Kali Linux." >&2; return 1; fi

  if [[ -z $mode && -t 0 ]]; then
    printf '%s\n' '1) Update Kali' '2) Kali setup' '3) Extra Git repositories' '4) Everything' '5) Check update health' '6) Repair'
    read -r -t 60 -p 'Choose [2]: ' choice || choice=''
    case ${choice:-2} in
      1) mode=update ;; 2) mode=setup ;; 3) mode=extras ;; 4) mode=all ;; 5) mode=check ;; 6) mode=repair ;;
      *) echo "Not a menu option" >&2; return 2 ;;
    esac
  fi
  mode=${mode:-setup}

  exec 9>/run/kali-setup.lock
  flock -n 9 || { echo "Another copy of this script is running." >&2; return 1; }

  # Set up the desktop user, not root. Under sudo, $HOME is /root.
  TARGET_USER=${TARGET_USER:-${SUDO_USER:-kali}}
  [[ $TARGET_USER != root ]] || TARGET_USER=kali
  TARGET_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6)
  [[ -d $TARGET_HOME ]] || { echo "User $TARGET_USER has no home directory. Set TARGET_USER=name." >&2; return 1; }
  ARCH=$(dpkg --print-architecture)

  exec > >(tee -a "$LOG_FILE") 2>&1
  echo "kali-setup --$mode for $TARGET_USER, $(date)"
  mkdir -p "$WORK_DIR"; cd / || return 1

  case $mode in
    check)  check_health ;;
    extras) install_extras ;;
    repair) repair; apt_update; check_health ;;
    update|setup|all)
      repair
      if apt_update && update_kali; then
        if [[ $mode != update ]]; then
          install_packages "${PACKAGES[@]}"
          system_info
          [[ $INSTALL_APPS != yes ]] || install_apps
          install_user_tools
          install_virtualbox
          configure_system
          configure_shell
        fi
        configure_nmap
        [[ $mode != all ]] || install_extras
      fi
      check_health ;;
  esac
  summary
  (( ${#FAILURES[@]} == 0 )) || return 1
  if [[ $reboot == yes ]]; then systemctl reboot; fi
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
