#!/usr/bin/env bash
# Ubuntu 24.04 XFCE desktop over VNC/noVNC + Cloudflare Quick Tunnel.
# Run with: sudo bash Kaggle_Ubuntu24_Desktop.sh
set -Eeuo pipefail

export DEBIAN_FRONTEND=noninteractive

DESKTOP_USER="cloudpc"
DESKTOP_DISPLAY=":1"
VNC_PORT="5901"
NOVNC_PORT="6080"
LOG_DIR="/tmp/kaggle-ubuntu22-desktop"
CF_LOG="${LOG_DIR}/cloudflared.log"
WS_LOG="${LOG_DIR}/websockify.log"

CF_PID=""
WS_PID=""
VNC_PASSWORD=""
VNC_SERVER=""
VNC_PASSWD=""
DESKTOP_HOME=""

die() {
    printf '\n[ERRO] %s\n' "$*" >&2
    exit 1
}

as_desktop() {
    runuser -u "$DESKTOP_USER" -- env \
        HOME="$DESKTOP_HOME" \
        USER="$DESKTOP_USER" \
        LOGNAME="$DESKTOP_USER" \
        "$@"
}

cleanup() {
    set +e
    printf '\n[INFO] Encerrando os serviços...\n'
    if [[ -n "${CF_PID}" ]]; then
        kill "${CF_PID}" 2>/dev/null
        wait "${CF_PID}" 2>/dev/null
    fi
    if [[ -n "${WS_PID}" ]]; then
        kill "${WS_PID}" 2>/dev/null
        wait "${WS_PID}" 2>/dev/null
    fi
    if id "${DESKTOP_USER}" >/dev/null 2>&1 && [[ -n "${DESKTOP_HOME}" && -n "${VNC_SERVER}" ]]; then
        as_desktop "${VNC_SERVER}" -kill "${DESKTOP_DISPLAY}" >/dev/null 2>&1
    fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

printf '%s\n' '=============================================================='
printf '%s\n' ' Ubuntu 24.04 Desktop | XFCE + Yaru + Chrome + noVNC'
printf '%s\n' '=============================================================='

[[ "${EUID}" -eq 0 ]] || die "Execute como root: sudo bash $0"
[[ "$(uname -m)" == "x86_64" ]] || die "Este script exige arquitetura x86_64/amd64."
[[ -f /etc/os-release ]] || die "Não foi possível identificar o sistema operacional."

# Este script foi adaptado para Ubuntu 24.04 (Noble).
# Em outro sistema, interrompe para evitar instalar pacotes incompatíveis.
# shellcheck disable=SC1091
source /etc/os-release
[[ "${ID:-}" == "ubuntu" && "${VERSION_ID:-}" == "24.04" ]] || \
    die "Sistema detectado: ${PRETTY_NAME:-desconhecido}. Este script requer Ubuntu 24.04 LTS."

printf '\n[1/6] Verificando acesso à Internet...\n'
python3 - <<'PY'
import sys
import urllib.request

try:
    request = urllib.request.Request(
        "https://github.com",
        headers={"User-Agent": "Mozilla/5.0"},
        method="HEAD",
    )
    with urllib.request.urlopen(request, timeout=12):
        pass
except Exception as exc:
    print(f"[ERRO] Sem acesso à Internet: {exc}", file=sys.stderr)
    print("Ative Internet nas configurações do Kaggle e execute novamente.", file=sys.stderr)
    sys.exit(1)
print("[OK] Internet disponível.")
PY

mkdir -p "${LOG_DIR}"
: > "${CF_LOG}"
: > "${WS_LOG}"

printf '\n[2/6] Atualizando o APT e instalando o desktop e dependências...\n'
apt-get update
apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    wget \
    openssl \
    python3 \
    xfce4 \
    xfce4-terminal \
    xfconf \
    tigervnc-standalone-server \
    tigervnc-tools \
    dbus-x11 \
    x11-xserver-utils \
    xfonts-base \
    yaru-theme-gtk \
    yaru-theme-icon \
    fonts-ubuntu \
    plank \
    ubuntu-wallpapers-noble \
    novnc \
    websockify

printf '\n[3/6] Instalando Google Chrome e cloudflared...\n'
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"; cleanup' EXIT

wget -q --show-progress \
    "https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb" \
    -O "${TMP_DIR}/google-chrome-stable_amd64.deb"
apt-get install -y --no-install-recommends "${TMP_DIR}/google-chrome-stable_amd64.deb"

wget -q --show-progress \
    "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64.deb" \
    -O "${TMP_DIR}/cloudflared-amd64.deb"
apt-get install -y --no-install-recommends "${TMP_DIR}/cloudflared-amd64.deb"

VNC_SERVER="$(command -v tigervncserver || command -v vncserver || true)"
VNC_PASSWD="$(command -v tigervncpasswd || command -v vncpasswd || true)"
[[ -n "${VNC_SERVER}" ]] || die "O comando tigervncserver não foi instalado."
[[ -n "${VNC_PASSWD}" ]] || die "O utilitário tigervncpasswd não foi instalado."
command -v websockify >/dev/null 2>&1 || die "O comando websockify não foi instalado."
command -v cloudflared >/dev/null 2>&1 || die "O comando cloudflared não foi instalado."
[[ -d /usr/share/novnc ]] || die "A pasta /usr/share/novnc não foi encontrada."

printf '\n[4/6] Criando e configurando o usuário do desktop...\n'
if ! id "${DESKTOP_USER}" >/dev/null 2>&1; then
    useradd --create-home --shell /bin/bash "${DESKTOP_USER}"
fi
DESKTOP_HOME="$(getent passwd "${DESKTOP_USER}" | cut -d: -f6)"
[[ -n "${DESKTOP_HOME}" && -d "${DESKTOP_HOME}" ]] || die "Não foi possível localizar a pasta pessoal de ${DESKTOP_USER}."

install -d -o "${DESKTOP_USER}" -g "${DESKTOP_USER}" \
    "${DESKTOP_HOME}/.vnc" \
    "${DESKTOP_HOME}/.config/plank/dock1/launchers" \
    "${DESKTOP_HOME}/.config/xfce4/xfconf/xfce-perchannel-xml"

cat > "${DESKTOP_HOME}/.config/plank/dock1/settings" <<'EOF'
[PlankDockPreferences]
Position=3
Alignment=3
Theme=Transparent
IconSize=48
HideMode=0
EOF

cat > "${DESKTOP_HOME}/.config/plank/dock1/launchers/chrome.dockitem" <<'EOF'
[PlankDockItemPreferences]
Launcher=file:///usr/share/applications/google-chrome.desktop
EOF

cat > "${DESKTOP_HOME}/.config/plank/dock1/launchers/terminal.dockitem" <<'EOF'
[PlankDockItemPreferences]
Launcher=file:///usr/share/applications/xfce4-terminal.desktop
EOF

cat > "${DESKTOP_HOME}/.config/plank/dock1/launchers/files.dockitem" <<'EOF'
[PlankDockItemPreferences]
Launcher=file:///usr/share/applications/thunar.desktop
EOF

cat > "${DESKTOP_HOME}/.vnc/xstartup" <<'EOF'
#!/bin/sh
unset SESSION_MANAGER
unset DBUS_SESSION_BUS_ADDRESS
export GTK_THEME="Yaru-dark"

startxfce4 &
XFCE_PID=$!

# Aguarda o xfconf iniciar para aplicar o tema e o papel de parede.
sleep 5
xfconf-query -c xsettings -p /Net/ThemeName --create -t string -s "Yaru-dark" 2>/dev/null || true
xfconf-query -c xsettings -p /Net/IconThemeName --create -t string -s "Yaru" 2>/dev/null || true
xfconf-query -c xsettings -p /Gtk/FontName --create -t string -s "Ubuntu 11" 2>/dev/null || true
xfconf-query -c xfwm4 -p /general/theme --create -t string -s "Yaru-dark" 2>/dev/null || true

WALLPAPER="$(find /usr/share/backgrounds -maxdepth 2 -type f -iname '*noble*' -print -quit 2>/dev/null || true)"
if [ -n "$WALLPAPER" ]; then
    for PROP in $(xfconf-query -c xfce4-desktop -l 2>/dev/null | grep 'last-image' || true); do
        xfconf-query -c xfce4-desktop -p "$PROP" -s "$WALLPAPER" 2>/dev/null || true
    done
fi

plank >/tmp/plank-cloudpc.log 2>&1 &
wait "$XFCE_PID"
EOF

chmod 700 "${DESKTOP_HOME}/.vnc/xstartup"
chown -R "${DESKTOP_USER}:${DESKTOP_USER}" \
    "${DESKTOP_HOME}/.vnc" \
    "${DESKTOP_HOME}/.config"

# TigerVNC passwords use only the first 8 characters; generate 8 random hex characters.
VNC_PASSWORD="$(openssl rand -hex 4)"
printf '%s\n' "${VNC_PASSWORD}" | as_desktop "${VNC_PASSWD}" -f > "${DESKTOP_HOME}/.vnc/passwd"
chmod 600 "${DESKTOP_HOME}/.vnc/passwd"
chown "${DESKTOP_USER}:${DESKTOP_USER}" "${DESKTOP_HOME}/.vnc/passwd"

printf '\n[5/6] Iniciando o servidor VNC e o noVNC...\n'
as_desktop "${VNC_SERVER}" -kill "${DESKTOP_DISPLAY}" >/dev/null 2>&1 || true
as_desktop "${VNC_SERVER}" "${DESKTOP_DISPLAY}" \
    -geometry 1366x768 \
    -depth 24 \
    -localhost yes \
    -SecurityTypes VncAuth \
    -PasswordFile "${DESKTOP_HOME}/.vnc/passwd"

python3 - "${VNC_PORT}" <<'PY'
import socket
import sys
import time

port = int(sys.argv[1])
for _ in range(30):
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=1):
            print("[OK] Servidor VNC pronto.")
            break
    except OSError:
        time.sleep(1)
else:
    raise SystemExit("[ERRO] O VNC não abriu a porta esperada (5901).")
PY

as_desktop websockify \
    --web=/usr/share/novnc \
    "127.0.0.1:${NOVNC_PORT}" \
    "127.0.0.1:${VNC_PORT}" \
    > "${WS_LOG}" 2>&1 &
WS_PID=$!

for _ in $(seq 1 30); do
    if curl -fsS --max-time 2 "http://127.0.0.1:${NOVNC_PORT}/vnc.html" >/dev/null; then
        break
    fi
    if ! kill -0 "${WS_PID}" 2>/dev/null; then
        cat "${WS_LOG}" >&2
        die "O websockify encerrou inesperadamente."
    fi
    sleep 1
done
curl -fsS --max-time 3 "http://127.0.0.1:${NOVNC_PORT}/vnc.html" >/dev/null || \
    die "O noVNC não respondeu na porta ${NOVNC_PORT}."

printf '\n[6/6] Criando o túnel Cloudflare...\n'
cloudflared tunnel --no-autoupdate --url "http://127.0.0.1:${NOVNC_PORT}" \
    > "${CF_LOG}" 2>&1 &
CF_PID=$!

TUNNEL_URL=""
for _ in $(seq 1 90); do
    TUNNEL_URL="$(grep -Eo 'https://[A-Za-z0-9-]+\.trycloudflare\.com' "${CF_LOG}" | head -n 1 || true)"
    if [[ -n "${TUNNEL_URL}" ]]; then
        break
    fi
    if ! kill -0 "${CF_PID}" 2>/dev/null; then
        cat "${CF_LOG}" >&2
        die "O cloudflared encerrou antes de criar o túnel."
    fi
    sleep 1
done

[[ -n "${TUNNEL_URL}" ]] || {
    cat "${CF_LOG}" >&2
    die "Não foi possível obter a URL do túnel em 90 segundos."
}

printf '\n'
printf '%s\n' '=============================================================='
printf '%s\n' '             DESKTOP UBUNTU 24.04 DISPONÍVEL'
printf '%s\n' '=============================================================='
printf 'LINK: %s/vnc.html?autoconnect=true&resize=remote\n' "${TUNNEL_URL}"
printf 'SENHA VNC: %s\n' "${VNC_PASSWORD}"
printf '\n%s\n' 'Abra o link e informe a senha VNC quando solicitado.'
printf '%s\n' 'Mantenha este processo/terminal em execução enquanto usar o desktop.'
printf '%s\n' 'Não compartilhe o link nem a senha com outras pessoas.'
printf '%s\n' '=============================================================='

MINUTES=0
while true; do
    sleep 60
    ((MINUTES += 1))
    if (( MINUTES % 5 == 0 )); then
        printf '[OK] Sessão ativa há %s minutos.\n' "${MINUTES}"
    fi
    if ! kill -0 "${CF_PID}" 2>/dev/null; then
        tail -n 40 "${CF_LOG}" >&2
        die "O túnel Cloudflare foi encerrado."
    fi
    if ! kill -0 "${WS_PID}" 2>/dev/null; then
        tail -n 40 "${WS_LOG}" >&2
        die "O serviço noVNC/websockify foi encerrado."
    fi
done
