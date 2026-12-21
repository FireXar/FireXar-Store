#!/usr/bin/env bash
# FireXar Store · Panel de administración TUI
set -Eeuo pipefail

ROOT="/opt/firexar-store"
APP_DIR="$ROOT/app"
INSTALLER_DIR="$APP_DIR/Instalador"
BACKUP_DIR="$ROOT/backups"
DB="$ROOT/data/firexar_store.sqlite3"
BOT="firexar-store-bot"
API="firexar-store-api"
VERSION="RC2 · CONTROL CENTER"

if [[ "$EUID" -ne 0 ]]; then
  echo "Abrí el panel como root: sudo firexar-store" >&2
  exit 1
fi
if [[ ! -d "$APP_DIR" || ! -x "$APP_DIR/venv/bin/python" ]]; then
  echo "No se encontró FireXar Store en $APP_DIR. No se realizó ningún cambio." >&2
  exit 1
fi

# Colores adaptativos: sin códigos ANSI cuando la salida no es una terminal.
if [[ -t 1 && "${TERM:-dumb}" != dumb ]]; then
  RESET=$'\033[0m'; BOLD=$'\033[1m'; DIM=$'\033[2m'
  RED=$'\033[38;5;203m'; GREEN=$'\033[38;5;114m'; AMBER=$'\033[38;5;214m'
  CYAN=$'\033[38;5;80m'; WHITE=$'\033[38;5;255m'; MUTED=$'\033[38;5;245m'
  BG=$'\033[48;5;235m'; PANEL=$'\033[48;5;236m'
else
  RESET=""; BOLD=""; DIM=""; RED=""; GREEN=""; AMBER=""; CYAN=""; WHITE=""; MUTED=""; BG=""; PANEL=""
fi

W=68
if [[ -t 1 ]]; then
  cols=$(tput cols 2>/dev/null || echo 80)
  (( cols < 54 )) && W=52 || { (( cols < 76 )) && W=$((cols-2)) || W=74; }
fi

repeat_char() { local ch="$1" n="$2"; printf '%*s' "$n" '' | tr ' ' "$ch"; }
line() { printf '%b\n' "${MUTED}$(repeat_char '─' "$W")${RESET}"; }
center() { local s="$1"; printf '%*s\n' "$(( (${#s} + W) / 2 ))" "$s"; }
clip() { local s="$1" max="$2"; (( ${#s} > max )) && s="${s:0:$((max-1))}…"; printf '%-*s' "$max" "$s"; }

state() { systemctl is-active "$1" 2>/dev/null || true; }
status_word() {
  case "$1" in
    active) printf '%b' "${GREEN}● EN LÍNEA${RESET}" ;;
    activating|reloading) printf '%b' "${AMBER}◐ INICIANDO${RESET}" ;;
    *) printf '%b' "${RED}● DETENIDO${RESET}" ;;
  esac
}
api_health() { curl -fsS --max-time 2 http://127.0.0.1:8000/health >/dev/null 2>&1; }
backup_count() { find "$BACKUP_DIR" -maxdepth 1 -type f -name 'firexar-store-*.tar.gz' 2>/dev/null | wc -l; }
latest_backup() { find "$BACKUP_DIR" -maxdepth 1 -type f -name 'firexar-store-*.tar.gz' -printf '%T@ %f\n' 2>/dev/null | sort -nr | head -n1 | cut -d' ' -f2-; }

pause() { echo; read -r -p "  ${MUTED}ENTER para volver al panel...${RESET} " _ || true; }
header() {
  clear 2>/dev/null || true
  printf '\n%b' "$AMBER$BOLD"
  center '╭──────────────────────────────────────────────────────────────╮'
  center '│                                                              │'
  center '│             ⚡  F I R E X A R   S T O R E                    │'
  center '│                  CONTROL CENTER                              │'
  center '│                                                              │'
  center '╰──────────────────────────────────────────────────────────────╯'
  printf '%b' "$RESET"
  printf '  %b%-*s%b %b%s%b\n' "$CYAN$BOLD" "$((W-22))" "PANEL DE ADMINISTRACIÓN" "$RESET" "$MUTED" "$VERSION" "$RESET"
  line
}

cpu_usage() {
  local idle_a total_a idle_b total_b
  read -r total_a idle_a < <(awk '/^cpu / {for(i=2;i<=NF;i++) total+=$i; print total, $5}' /proc/stat)
  sleep 0.25
  read -r total_b idle_b < <(awk '/^cpu / {for(i=2;i<=NF;i++) total+=$i; print total, $5}' /proc/stat)
  awk -v ta="$total_a" -v tb="$total_b" -v ia="$idle_a" -v ib="$idle_b" 'BEGIN {d=tb-ta; if(d<=0) print "N/D"; else printf "%d%%", (100*(d-(ib-ia))/d)+0.5}'
}
server_ip() {
  local ip
  ip=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}')
  [[ -n "$ip" ]] || ip=$(hostname -I 2>/dev/null | awk '{print $1}')
  printf '%s' "${ip:-N/D}"
}
keys_used() {
  [[ -s "$DB" ]] || { printf 'N/D'; return; }
  "$APP_DIR/venv/bin/python" - "$DB" <<'PYDB' 2>/dev/null || printf 'N/D'
import sqlite3, sys
con = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True, timeout=2)
try:
    exists = con.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='licenses'").fetchone()
    if not exists:
        print("N/D")
    else:
        print(con.execute("SELECT COUNT(*) FROM licenses WHERE status='used'").fetchone()[0])
finally:
    con.close()
PYDB
}
system_summary() {
  local bot api health dbstate total used free cache ram_pct cpu os ip key_count keygen disk up host
  bot=$(state "$BOT"); api=$(state "$API")
  if api_health; then health="${GREEN}● RESPONDE${RESET}"; else health="${RED}● SIN RESPUESTA${RESET}"; fi
  [[ -s "$DB" ]] && dbstate="${GREEN}● CONECTADA${RESET}" || dbstate="${AMBER}● PENDIENTE${RESET}"
  read -r total used free cache < <(free -h 2>/dev/null | awk '/^Mem:/ {print $2, $3, $4, $6}')
  ram_pct=$(free 2>/dev/null | awk '/^Mem:/ {if($2>0) printf "%.2f%%", ($3/$2)*100; else print "N/D"}')
  cpu=$(cpu_usage)
  os=$(awk -F= '/^PRETTY_NAME=/ {gsub(/^"|"$/, "", $2); print $2; exit}' /etc/os-release 2>/dev/null)
  ip=$(server_ip)
  key_count=$(keys_used)
  [[ "$bot" == active ]] && keygen="${GREEN}● ON${RESET}" || keygen="${RED}● OFF${RESET}"
  disk=$(df -h "$ROOT" 2>/dev/null | awk 'NR==2 {print $3 "/" $2}')
  up=$(uptime -p 2>/dev/null | sed 's/^up //')
  host=$(hostname -s 2>/dev/null || hostname)
  printf '  %bESTADO DE PLATAFORMA%b\n' "$WHITE$BOLD" "$RESET"
  printf '  ┌──────────────────────────────┬──────────────────────────────┐\n'
  printf '  │  BOT TELEGRAM                │  API LOCAL                   │\n'
  printf '  │  %-28b │  %-28b │\n' "$(status_word "$bot")" "$(status_word "$api")"
  printf '  ├──────────────────────────────┼──────────────────────────────┤\n'
  printf '  │  SALUD API                  │  BASE DE DATOS               │\n'
  printf '  │  %-28b │  %-28b │\n' "$health" "$dbstate"
  printf '  └──────────────────────────────┴──────────────────────────────┘\n'
  printf '  %bSISTEMA%b  %-30s  %bIP%b %s\n' "$MUTED" "$RESET" "$(clip "${os:-N/D}" 30)" "$MUTED" "$RESET" "$ip"
  printf '  %bRAM TOTAL%b %-10s  %bLIBRE%b %-10s  %bUSADA%b %-10s\n' "$MUTED" "$RESET" "${total:-N/D}" "$MUTED" "$RESET" "${free:-N/D}" "$MUTED" "$RESET" "${used:-N/D}"
  printf '  %bUSO RAM%b %-10s  %bCACHE%b %-10s  %bCPU%b %s\n' "$MUTED" "$RESET" "${ram_pct:-N/D}" "$MUTED" "$RESET" "${cache:-N/D}" "$MUTED" "$RESET" "$cpu"
  printf '  %bKEYS USADAS%b %-8s  %bKEYGEN%b %b\n' "$MUTED" "$RESET" "$key_count" "$MUTED" "$RESET" "$keygen"
  printf '  %bHOST%b %-18s  %bDISCO%b %-13s  %bUPTIME%b %s\n' "$MUTED" "$RESET" "$(clip "$host" 18)" "$MUTED" "$RESET" "${disk:-N/D}" "$MUTED" "$RESET" "${up:-N/D}"
  printf '  %bBACKUPS%b %s\n' "$MUTED" "$RESET" "$(backup_count)"
}

menu_item() { printf '  %b%-4s%b %b%-25s%b %b%s%b\n' "$AMBER$BOLD" "$1" "$RESET" "$WHITE" "$2" "$RESET" "$MUTED" "$3" "$RESET"; }

show_logs() {
  echo; echo "  ${WHITE}${BOLD}REGISTROS DEL SISTEMA${RESET}"
  echo "  [1] Bot Telegram   [2] API   [3] Ambos   [0] Volver"
  read -r -p "  Selección: " pick
  case "$pick" in
    1) journalctl -u "$BOT" -n 70 --no-pager -o short-iso || true ;;
    2) journalctl -u "$API" -n 70 --no-pager -o short-iso || true ;;
    3) journalctl -u "$BOT" -u "$API" -n 100 --no-pager -o short-iso || true ;;
    0) return ;;
    *) echo "  Opción inválida." ;;
  esac
  pause
}

make_backup() {
  if [[ ! -x "$INSTALLER_DIR/backup.sh" ]]; then echo "  ${RED}No se encontró el módulo de backup.${RESET}"; return 1; fi
  echo; echo "  ${CYAN}Creando respaldo de FireXar Store...${RESET}"
  bash "$INSTALLER_DIR/backup.sh"
}

restore_backup() {
  mkdir -p "$BACKUP_DIR"
  mapfile -t files < <(find "$BACKUP_DIR" -maxdepth 1 -type f -name 'firexar-store-*.tar.gz' -printf '%T@ %p\n' | sort -nr | cut -d' ' -f2-)
  if (( ${#files[@]} == 0 )); then echo "  ${AMBER}Todavía no hay respaldos disponibles.${RESET}"; return 1; fi
  echo; echo "  ${WHITE}${BOLD}CENTRO DE RESTAURACIÓN${RESET}"
  local i=1 f
  for f in "${files[@]}"; do printf '  %b[%02d]%b %-39s %s\n' "$AMBER" "$i" "$RESET" "$(basename "$f")" "$(du -h "$f" | awk '{print $1}')"; ((i+=1)); done
  echo "  [0] Cancelar"
  local choice
  read -r -p "  Elegí el respaldo: " choice
  [[ "$choice" == 0 ]] && return 0
  [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#files[@]} )) || { echo "  Selección inválida."; return 1; }
  local archive="${files[$((choice-1))]}" tmp confirm
  if [[ -f "$archive.sha256" ]]; then
    (cd "$(dirname "$archive")" && sha256sum -c "$(basename "$archive").sha256") || { echo "  ${RED}Checksum incorrecto. Restauración bloqueada.${RESET}"; return 1; }
  else
    echo "  ${AMBER}Aviso: el respaldo no tiene checksum SHA256.${RESET}"
  fi
  if tar -tzf "$archive" | grep -Eq '(^/|(^|/)\.\.(/|$))'; then echo "  ${RED}Archivo con rutas no seguras. Cancelado.${RESET}"; return 1; fi
  tmp=$(mktemp -d "$ROOT/restore-check.XXXXXX")
  if ! tar -xzf "$archive" -C "$tmp"; then rm -rf "$tmp"; echo "  No se pudo leer el respaldo."; return 1; fi
  if [[ ! -f "$tmp/.env" || ! -d "$tmp/app" || ! -d "$tmp/data" ]]; then rm -rf "$tmp"; echo "  El respaldo no contiene .env, app y data. No se modificó el sistema."; return 1; fi
  echo; echo "  Se reemplazarán la aplicación, configuración y base de datos actuales."
  echo "  Se guardará un backup automático del estado actual antes de restaurar."
  read -r -p "  Escribí RESTAURAR para continuar: " confirm
  if [[ "$confirm" != RESTAURAR ]]; then rm -rf "$tmp"; echo "  Restauración cancelada."; return 0; fi
  make_backup
  systemctl stop "$BOT" "$API" || true
  install -m 640 -o root -g firexar "$tmp/.env" "$APP_DIR/.env"
  rm -rf "$APP_DIR/app" "$APP_DIR/tests"
  cp -a "$tmp/app" "$APP_DIR/app"
  [[ -d "$tmp/tests" ]] && cp -a "$tmp/tests" "$APP_DIR/tests"
  rm -rf "$ROOT/data"; cp -a "$tmp/data" "$ROOT/data"
  chown -R root:firexar "$APP_DIR"; chown -R firexar:firexar "$ROOT/data"
  chmod 640 "$APP_DIR/.env"
  [[ -f "$tmp/etc/systemd/system/$BOT.service" ]] && cp -a "$tmp/etc/systemd/system/$BOT.service" "/etc/systemd/system/$BOT.service"
  [[ -f "$tmp/etc/systemd/system/$API.service" ]] && cp -a "$tmp/etc/systemd/system/$API.service" "/etc/systemd/system/$API.service"
  rm -rf "$tmp"; systemctl daemon-reload; systemctl start "$BOT" "$API"
  echo "  ${GREEN}Restauración aplicada. Revisá el estado de los servicios.${RESET}"
}

while true; do
  header
  system_summary
  line
  printf '  %bGESTIÓN DE SERVICIOS%b\n' "$WHITE$BOLD" "$RESET"
  menu_item 01 "Iniciar servicios" "Levantar bot + API"
  menu_item 02 "Detener servicios" "Pausa controlada"
  menu_item 03 "Reiniciar servicios" "Aplicar reinicio"
  menu_item 04 "Estado detallado" "Systemd + procesos"
  menu_item 05 "Registros en vivo" "Diagnóstico de actividad"
  echo
  printf '  %bDATOS Y MANTENIMIENTO%b\n' "$WHITE$BOLD" "$RESET"
  menu_item 06 "Crear backup" "Respaldo + SHA256"
  menu_item 07 "Restaurar backup" "Restauración protegida"
  menu_item 08 "Actualizar sistema" "Desde paquete local validado"
  menu_item 09 "Verificar instalación" "Compilación + pruebas"
  echo
  line
  printf '  %b00%b  Salir del panel     %b·%b  Comando: %bfirexar-store%b\n' "$AMBER$BOLD" "$RESET" "$MUTED" "$RESET" "$CYAN" "$RESET"
  echo
  read -r -p "  ${AMBER}${BOLD}SELECCIONÁ UNA OPCIÓN  › ${RESET}" option || exit 0
  case "$option" in
    1|01) systemctl start "$BOT" "$API"; echo "  ${GREEN}Solicitud de inicio enviada.${RESET}"; pause ;;
    2|02)
      echo "  ${AMBER}Esto detendrá el bot y la API.${RESET}"
      read -r -p "  Escribí DETENER para confirmar: " confirm
      if [[ "$confirm" == DETENER ]]; then systemctl stop "$BOT" "$API"; echo "  Servicios detenidos."; else echo "  Operación cancelada."; fi
      pause ;;
    3|03) systemctl restart "$BOT" "$API"; echo "  ${GREEN}Servicios reiniciados.${RESET}"; pause ;;
    4|04) echo; systemctl status "$BOT" "$API" --no-pager -l || true; pause ;;
    5|05) show_logs ;;
    6|06) make_backup; pause ;;
    7|07) restore_backup; pause ;;
    8|08)
      echo; echo "  Para actualizar, indicá la carpeta del paquete NUEVO ya extraído."
      echo "  Debe contener app/, Instalador/ y requirements.txt."
      read -r -p "  Ruta del paquete: " src
      if [[ -n "$src" ]]; then
        if [[ -x "$INSTALLER_DIR/actualizar.sh" ]]; then bash "$INSTALLER_DIR/actualizar.sh" "$src"; else echo "  No se encontró actualizar.sh."; fi
      fi
      pause ;;
    9|09) echo; bash "$INSTALLER_DIR/verificar.sh"; pause ;;
    0|00) echo; echo "  ${AMBER}FireXar Store — sesión finalizada.${RESET}"; exit 0 ;;
    *) echo "  ${RED}Opción no válida. Elegí una opción del panel.${RESET}"; pause ;;
  esac
done
