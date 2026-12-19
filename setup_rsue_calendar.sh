#!/usr/bin/env bash
set -euo pipefail

# ---------- цвета ----------
if [ -t 1 ]; then
  G="\e[32m"; Y="\e[33m"; R="\e[31m"; B="\e[36m"; N="\e[0m"
else
  G=""; Y=""; R=""; B=""; N=""
fi
info()  { echo -e "${B}[i]${N} $*"; }
ok()    { echo -e "${G}[+]${N} $*"; }
warn()  { echo -e "${Y}[!]${N} $*"; }
err()   { echo -e "${R}[x]${N} $*" >&2; }

# ---------- зависимости ----------
for cmd in python3 curl systemctl; do
  command -v "$cmd" >/dev/null 2>&1 || { err "Не найдена команда: $cmd"; exit 1; }
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PARSER="${SCRIPT_DIR}/schedule_to_ics.py"

WORK_DIR="${HOME}/.local/share/rsue-schedule"
JSON_FILE="${WORK_DIR}/schedule.json"
ICS_FILE="${WORK_DIR}/schedule.ics"
UPDATE_SCRIPT="${WORK_DIR}/update_schedule.sh"

NOCTALIA_CONFIG="${HOME}/.config/noctalia/settings.toml"
SYSTEMD_DIR="${HOME}/.config/systemd/user"

# ============================================================
#  РЕЖИМ УДАЛЕНИЯ
# ============================================================
uninstall() {
  echo
  info "Удаление расписания РГЭУ из Noctalia и systemd"
  echo

  # найти все аккаунты rsue_* в конфиге
  local accounts=()
  if [ -f "$NOCTALIA_CONFIG" ]; then
    while IFS= read -r line; do
      accounts+=("$line")
    done < <(grep -oE '^\[calendar\.account\.(rsue_[a-z0-9_]+)\]' "$NOCTALIA_CONFIG" 2>/dev/null | sed -E 's/^\[calendar\.account\.(.*)\]$/\1/' || true)
  fi

  if [ ${#accounts[@]} -eq 0 ]; then
    warn "Аккаунты rsue_* в ${NOCTALIA_CONFIG} не найдены."
  else
    info "Найдены аккаунты: ${accounts[*]}"
  fi

  echo
  info "Будет удалено:"
  echo "  • systemd-юниты: rsue-ics-http.service, rsue-schedule-update.service/.timer"
  echo "  • аккаунты rsue_* из ${NOCTALIA_CONFIG}"
  echo "  • каталог ${WORK_DIR}"
  echo
  read -rp "Удалить всё? [y/N]: " CONFIRM
  if [[ ! "$CONFIRM" =~ ^[YyДд]$ ]]; then
    warn "Отменено."
    exit 0
  fi

  # 1) остановить и отключить сервисы
  info "[1/4] Останавливаю и отключаю systemd-сервисы..."
  systemctl --user disable --now rsue-ics-http.service 2>/dev/null || true
  systemctl --user disable --now rsue-schedule-update.timer 2>/dev/null || true
  systemctl --user stop rsue-schedule-update.service 2>/dev/null || true
  ok "Сервисы остановлены."

  # 2) удалить юниты
  info "[2/4] Удаляю файлы юнитов..."
  rm -f "${SYSTEMD_DIR}/rsue-ics-http.service" \
        "${SYSTEMD_DIR}/rsue-schedule-update.service" \
        "${SYSTEMD_DIR}/rsue-schedule-update.timer"
  systemctl --user daemon-reload
  ok "Юниты удалены."

  # 3) удалить аккаунты из settings.toml
  info "[3/4] Удаляю аккаунты из ${NOCTALIA_CONFIG}..."
  if [ -f "$NOCTALIA_CONFIG" ] && [ ${#accounts[@]} -gt 0 ]; then
    python3 - "$NOCTALIA_CONFIG" "${accounts[@]}" <<'PY'
import re, sys

cfg = sys.argv[1]
targets = set(sys.argv[2:])
text = open(cfg, encoding="utf-8").read()

# разбить на секции по заголовкам [calendar.account.xxx]
parts = re.split(r'(?m)^(?=\[)', text)
out = []
removed = 0
for part in parts:
    m = re.match(r'^\[calendar\.account\.([a-z0-9_]+)\]', part)
    if m and m.group(1) in targets:
        removed += 1
        continue
    out.append(part)

new = "".join(out)
# схлопнуть лишние пустые строки
new = re.sub(r'\n{3,}', '\n\n', new).rstrip() + "\n"
open(cfg, "w", encoding="utf-8").write(new)
print(f"Удалено секций: {removed}")
PY
    ok "Аккаунты удалены из конфига."
  else
    warn "Нечего удалять из конфига."
  fi

  # 4) удалить рабочий каталог
  info "[4/4] Удаляю ${WORK_DIR}..."
  rm -rf "$WORK_DIR"
  ok "Каталог удалён."

  echo
  ok "Удаление завершено. Перезапустите Noctalia."
}

# ============================================================
#  РЕЖИМ УСТАНОВКИ
# ============================================================
install() {
  if [ ! -f "$PARSER" ]; then
    err "Не найден ${PARSER}. Положите schedule_to_ics.py рядом со скриптом."
    exit 1
  fi

  echo
  info "Настройка расписания РГЭУ (РИНХ) → Noctalia"
  echo

  read -rp "Группа [ПИ-811]: " GROUP_NAME
  GROUP_NAME="${GROUP_NAME:-ПИ-811}"

  read -rp "Порт локального HTTP-сервера [8765]: " PORT
  PORT="${PORT:-8765}"

  GROUP_ENCODED=$(python3 -c "import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1]))" "$GROUP_NAME")
  API_URL="https://rasp-api.rsue.ru/api/v1/schedule/lessons/${GROUP_ENCODED}/"

  ICS_URL="http://127.0.0.1:${PORT}/schedule.ics"
  ACCOUNT_ID="rsue_$(echo "$GROUP_NAME" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9_')"

  echo
  info "Проверка группы в API..."
  if ! curl -fsS "$API_URL" -o /tmp/_rsue_check.json; then
    err "Не удалось получить расписание для '${GROUP_NAME}'."
    exit 1
  fi
  if grep -q '"detail"' /tmp/_rsue_check.json 2>/dev/null; then
    err "API вернул ошибку: $(cat /tmp/_rsue_check.json)"
    exit 1
  fi
  ok "Группа найдена: ${GROUP_NAME}"

  echo
  info "Будут выполнены действия:"
  echo "  • скачать JSON и сгенерировать ICS в ${WORK_DIR}"
  echo "  • поднять HTTP-сервер на 127.0.0.1:${PORT}"
  echo "  • добавить аккаунт '${ACCOUNT_ID}' в ${NOCTALIA_CONFIG}"
  echo "  • включить таймер обновления каждые 6 часов (00/06/12/18)"
  echo
  read -rp "Продолжить? [Y/n]: " CONFIRM
  CONFIRM="${CONFIRM:-Y}"
  if [[ ! "$CONFIRM" =~ ^[YyДд]$ ]]; then
    warn "Отменено."
    exit 0
  fi

  mkdir -p "$WORK_DIR" "$SYSTEMD_DIR"

  # 1) update-скрипт
  info "[1/5] Создаю скрипт обновления..."
  cat > "$UPDATE_SCRIPT" <<EOF
#!/usr/bin/env bash
set -euo pipefail
curl -fsS "${API_URL}" -o "${JSON_FILE}"
python3 "${PARSER}" "${JSON_FILE}" "${ICS_FILE}" "${GROUP_NAME}"
EOF
  chmod +x "$UPDATE_SCRIPT"
  ok "Готово: ${UPDATE_SCRIPT}"

  # 2) первый ICS
  info "[2/5] Первая генерация ICS..."
  bash "$UPDATE_SCRIPT"
  ok "ICS создан: ${ICS_FILE}"

  # 3) HTTP-сервис
  info "[3/5] Настраиваю HTTP-сервис..."
  cat > "${SYSTEMD_DIR}/rsue-ics-http.service" <<EOF
[Unit]
Description=Локальный HTTP-сервер для ICS расписания РГЭУ
After=network.target

[Service]
Type=simple
ExecStart=/usr/bin/python3 -m http.server ${PORT} --directory ${WORK_DIR}
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
EOF
  ok "Юнит создан: rsue-ics-http.service"

  # 4) Noctalia
  info "[4/5] Добавляю аккаунт в Noctalia..."
  mkdir -p "$(dirname "$NOCTALIA_CONFIG")"
  if [ -f "$NOCTALIA_CONFIG" ] && grep -q "^\[calendar\.account\.${ACCOUNT_ID}\]" "$NOCTALIA_CONFIG"; then
    warn "Аккаунт ${ACCOUNT_ID} уже есть — пропускаю."
  else
    cat >> "$NOCTALIA_CONFIG" <<EOF

[calendar.account.${ACCOUNT_ID}]
type = "ics"
name = "РГЭУ РИНХ ${GROUP_NAME}"
server_url = "${ICS_URL}"
color = "#4A90D9"
EOF
    ok "Аккаунт '${ACCOUNT_ID}' добавлен."
  fi

  # 5) таймер
  info "[5/5] Настраиваю таймер обновления..."
  cat > "${SYSTEMD_DIR}/rsue-schedule-update.service" <<EOF
[Unit]
Description=Обновление ICS расписания РГЭУ
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/bin/bash ${UPDATE_SCRIPT}
EOF

  cat > "${SYSTEMD_DIR}/rsue-schedule-update.timer" <<EOF
[Unit]
Description=Обновление расписания РГЭУ каждые 6 часов

[Timer]
OnCalendar=*-*-* 00,06,12,18:00:00
Persistent=true
Unit=rsue-schedule-update.service

[Install]
WantedBy=timers.target
EOF
  ok "Юниты созданы."

  info "Перезагружаю systemd и включаю сервисы..."
  systemctl --user daemon-reload
  systemctl --user enable --now rsue-ics-http.service >/dev/null 2>&1 || warn "Не удалось включить rsue-ics-http.service"
  systemctl --user enable --now rsue-schedule-update.timer >/dev/null 2>&1 || warn "Не удалось включить rsue-schedule-update.timer"

  echo
  ok "Настройка завершена."
  echo
  echo "  ICS URL:       ${ICS_URL}"
  echo "  Аккаунт:       ${ACCOUNT_ID}"
  echo "  JSON:          ${JSON_FILE}"
  echo "  ICS:           ${ICS_FILE}"
  echo
  echo "Проверка:"
  echo "  systemctl --user status rsue-ics-http.service"
  echo "  systemctl --user list-timers | grep rsue"
  echo "  curl -s ${ICS_URL} | head"
  echo
  info "Перезапустите Noctalia, чтобы аккаунт появился в календаре."
}

# ============================================================
#  ГЛАВНОЕ МЕНЮ
# ============================================================
case "${1:-}" in
  -u|--uninstall|uninstall)
    uninstall
    ;;
  -i|--install|install)
    install
    ;;
  "")
    echo
    info "Что сделать?"
    echo "  1) Установить / перенастроить"
    echo "  2) Удалить всё"
    echo "  0) Выход"
    echo
    read -rp "Выбор [1]: " CHOICE
    CHOICE="${CHOICE:-1}"
    case "$CHOICE" in
      1) install ;;
      2) uninstall ;;
      0) exit 0 ;;
      *) err "Неверный выбор."; exit 1 ;;
    esac
    ;;
  -h|--help|help)
    echo "Использование:"
    echo "  $0              — интерактивное меню"
    echo "  $0 --install    — установить/перенастроить"
    echo "  $0 --uninstall  — удалить всё"
    ;;
  *)
    err "Неизвестный аргумент: $1"
    echo "Используйте --help"
    exit 1
    ;;
esac
