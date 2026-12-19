<<<<<<< HEAD
# noctalia_rsue_sheduler
=======
# Расписание РГЭУ (РИНХ) → Noctalia

Скрипт забирает расписание группы с публичного API РГЭУ (РИНХ), превращает его в ICS-календарь и подключает к календарю Noctalia через локальный HTTP-сервер. Обновление — каждые 6 часов через systemd-таймер.
При разработке использовалась документация https://fresh-milkshake.github.io/rsue-schedule-api-docs/

## Состав

| Файл | Назначение |
|---|---|
| `setup_rsue_calendar.sh` | Интерактивная установка / удаление / перенастройка |
| `schedule_to_ics.py` | Парсер JSON → ICS |

## Требования

- Linux с systemd (user-сессия)
- Noctalia с поддержкой ICS-аккаунтов в календаре

## Установка

```bash
chmod +x setup_rsue_calendar.sh schedule_to_ics.py
./setup_rsue_calendar.sh
```
Скрипт спросит:

    Группу — по умолчанию ПИ-811. Enter — оставить.
    Порт локального HTTP-сервера — по умолчанию 8765. Enter — оставить.
>>>>>>> 0b74807 (first commit)
