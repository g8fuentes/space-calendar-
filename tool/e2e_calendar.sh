#!/usr/bin/env bash
# Roda dentro do emulador do GitHub Actions (.github/workflows/agenda-e2e.yml).
# 1) cria uma agenda local com eventos fictícios no Calendar Provider;
# 2) roda o teste integration_test/device_calendar_test.dart;
# 3) enquanto isso, toca em "Permitir" no pedido de permissão e tira capturas.
set -uo pipefail
cd "$(dirname "$0")/.."
PKG=com.guilhermefuentes.rotina_quest
SHOTS=build/e2e-shots
mkdir -p "$SHOTS"

adb wait-for-device
until [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = 1 ]; do sleep 2; done
echo "Fuso do emulador: $(adb shell date +%Z%z | tr -d '\r')"

ACC='account_name=teste@exemplo.com&account_type=LOCAL'
adb shell "content insert --uri 'content://com.android.calendar/calendars?caller_is_syncadapter=true&$ACC' \
  --bind account_name:s:teste@exemplo.com --bind account_type:s:LOCAL --bind name:s:Teste \
  --bind calendar_displayName:s:Teste --bind calendar_access_level:i:700 \
  --bind ownerAccount:s:teste@exemplo.com --bind visible:i:1 --bind sync_events:i:1 \
  --bind calendar_timezone:s:UTC"
CAL=$(adb shell content query --uri content://com.android.calendar/calendars --projection _id \
  | sed -n 's/.*_id=\([0-9]*\).*/\1/p' | tail -1)
echo "Agenda criada: $CAL"

# Horários calculados no fuso do emulador.
OFFSET=$(adb shell date +%z | tr -d '\r')
eval "$(python3 - "$OFFSET" <<'PY'
import sys, datetime as dt
o = sys.argv[1]; sign = 1 if o[0] == '+' else -1
tz = dt.timezone(sign * dt.timedelta(hours=int(o[1:3]), minutes=int(o[3:5])))
now = dt.datetime.now(tz)
day = now.replace(hour=0, minute=0, second=0, microsecond=0)
ms = lambda d: int(d.timestamp() * 1000)
monday = day - dt.timedelta(days=day.weekday())
tomorrow = day + dt.timedelta(days=1)
old = day - dt.timedelta(days=60)
until = (now - dt.timedelta(days=10)).astimezone(dt.timezone.utc).strftime('%Y%m%dT%H%M%SZ')
utc_today = dt.datetime(now.year, now.month, now.day, tzinfo=dt.timezone.utc)
print(f"ACADEMIA={ms(monday.replace(hour=7))}")
print(f"REUNIAO_INI={ms(tomorrow.replace(hour=14))}")
print(f"REUNIAO_FIM={ms(tomorrow.replace(hour=15, minute=30))}")
print(f"CANCEL_INI={ms(tomorrow.replace(hour=9))}")
print(f"CANCEL_FIM={ms(tomorrow.replace(hour=10))}")
print(f"FERIADO={ms(utc_today)}")
print(f"FERIADO_FIM={ms(utc_today + dt.timedelta(days=1))}")
print(f"INGLES={ms(old.replace(hour=19))}")
print(f"UNTIL={until}")
PY
)"

ev() { adb shell "content insert --uri content://com.android.calendar/events --bind calendar_id:i:$CAL --bind eventTimezone:s:UTC $*"; }
ev "--bind title:s:Academia --bind dtstart:l:$ACADEMIA --bind duration:s:P3600S --bind rrule:s:'FREQ=WEEKLY;BYDAY=MO,WE,FR'"
ev "--bind title:s:Reunião --bind dtstart:l:$REUNIAO_INI --bind dtend:l:$REUNIAO_FIM"
ev "--bind title:s:Cancelado --bind dtstart:l:$CANCEL_INI --bind dtend:l:$CANCEL_FIM --bind eventStatus:i:2"
ev "--bind title:s:Feriado --bind dtstart:l:$FERIADO --bind dtend:l:$FERIADO_FIM --bind allDay:i:1"
ev "--bind title:s:Inglês --bind dtstart:l:$INGLES --bind duration:s:P3600S --bind rrule:s:'FREQ=WEEKLY;BYDAY=TU,TH;UNTIL=$UNTIL'"
echo "Eventos na agenda do sistema:"
adb shell content query --uri content://com.android.calendar/events --projection title:dtstart:dtend:duration:rrule:allDay:eventStatus

# Toca em Permitir quando o pedido aparecer, e tira capturas a cada 3 s.
(
  n=0; allowed=0
  while true; do
    n=$((n + 1))
    adb exec-out screencap -p > "$SHOTS/$(printf %03d $n).png" 2>/dev/null
    if [ $allowed = 0 ]; then
      adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
      XY=$(adb shell cat /sdcard/ui.xml 2>/dev/null | python3 -c '
import re, sys
x = sys.stdin.read()
for m in re.finditer(r"<node [^>]*>", x):
    n = m.group(0)
    if "permission_allow" in n or re.search(r"text=\"(Allow|Permitir)\"", n):
        b = re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"", n)
        if b:
            a = list(map(int, b.groups())); print((a[0]+a[2])//2, (a[1]+a[3])//2); break
')
      if [ -n "$XY" ]; then
        echo "Pedido de permissão na tela: tocando em Permitir ($XY)"
        adb exec-out screencap -p > "$SHOTS/permissao.png"
        adb shell input tap $XY
        allowed=1
      fi
    fi
    sleep 3
  done
) &
TAPPER=$!

flutter test integration_test/device_calendar_test.dart -d emulator-5554 2>&1 | tee build/e2e.log
STATUS=${PIPESTATUS[0]}
kill $TAPPER 2>/dev/null
echo "Permissão concedida: $(adb shell dumpsys package $PKG | grep -m1 'READ_CALENDAR' | tr -d '\r')"
exit $STATUS
