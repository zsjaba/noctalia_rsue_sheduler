#!/usr/bin/env python3
import json, sys, hashlib
from datetime import datetime, timezone


def parse_json_to_ics(json_path, ics_path, group_name="ПИ-811"):
    with open(json_path, "r", encoding="utf-8") as f:
        data = json.load(f)

    lines = [
        "BEGIN:VCALENDAR",
        "VERSION:2.0",
        "PRODID:-//RSVE Schedule Parser//RU",
        "CALSCALE:GREGORIAN",
        "METHOD:PUBLISH",
        f"X-WR-CALNAME:РГЭУ РИНХ {group_name}",
        "X-WR-TIMEZONE:Europe/Moscow",
    ]

    for week in data.get("weeks", []):
        for day in week.get("days", []):
            date_str = day.get("date")
            if not date_str:
                continue
            for pair in day.get("pairs", []):
                for lesson in pair.get("lessons", []):
                    start_t = pair["startTime"][:5]
                    end_t = pair["endTime"][:5]
                    start_dt = datetime.strptime(f"{date_str} {start_t}", "%d.%m.%Y %H:%M")
                    end_dt = datetime.strptime(f"{date_str} {end_t}", "%d.%m.%Y %H:%M")

                    subject = lesson.get("subject", "Занятие")
                    audience = lesson.get("audience", "")
                    teacher = lesson.get("teacher", {}).get("name", "")
                    kind = lesson.get("kind", {}).get("shortName", "")
                    subgroup = lesson.get("subgroup", {}).get("name", "")
                    if subgroup and subgroup != "Нет подгруппы":
                        subject += f" ({subgroup})"

                    description = f"{kind} | {teacher} | ауд. {audience}"
                    uid = hashlib.md5(
                        f"{date_str}{start_t}{subject}{audience}".encode()
                    ).hexdigest()

                    now_utc = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
                    lines += [
                        "BEGIN:VEVENT",
                        f"UID:{uid}@rsue-schedule",
                        f"DTSTAMP:{now_utc}",
                        f"DTSTART;TZID=Europe/Moscow:{start_dt.strftime('%Y%m%dT%H%M%S')}",
                        f"DTEND;TZID=Europe/Moscow:{end_dt.strftime('%Y%m%dT%H%M%S')}",
                        f"SUMMARY:{subject}",
                        f"LOCATION:{audience}",
                        f"DESCRIPTION:{description}",
                        "END:VEVENT",
                    ]

    lines.append("END:VCALENDAR")
    with open(ics_path, "w", encoding="utf-8") as f:
        f.write("\r\n".join(lines))
    print(f"ICS записан: {ics_path}")


if __name__ == "__main__":
    if len(sys.argv) < 3:
        print("Использование: schedule_to_ics.py <вход.json> <выход.ics> [группа]")
        sys.exit(1)
    parse_json_to_ics(
        sys.argv[1], sys.argv[2],
        sys.argv[3] if len(sys.argv) > 3 else "ПИ-811",
    )
