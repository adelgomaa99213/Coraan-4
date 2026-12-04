#!/usr/bin/env bash
# تحميل مصحف الشيخ محمود خليل الحصري (آية بآية) من everyayah.com ثم ضغطه إلى Opus
# الناتج: app/src/main/assets/audio/SSSAAA.opus  (سورة 3 أرقام + آية 3 أرقام)
#
# متغيرات اختيارية:
#   RECITER   مجلد القارئ على الموقع      (الافتراضي Husary_128kbps)
#   BASE_URL  عنوان الملفات                (الافتراضي https://everyayah.com/data/$RECITER)
#   OUT_DIR   مجلد الإخراج                 (الافتراضي app/src/main/assets/audio)
#   SURAHS    قائمة سور للاختبار مثل "1 112" (الافتراضي كل السور)
#   JOBS      عدد العمليات المتوازية      (الافتراضي 6)
set -uo pipefail

RECITER="${RECITER:-Husary_128kbps}"
BASE_URL="${BASE_URL:-https://everyayah.com/data/${RECITER}}"
OUT_DIR="${OUT_DIR:-app/src/main/assets/audio}"
JOBS="${JOBS:-8}"
PASSES="${PASSES:-5}"   # عدد جولات إعادة المحاولة للملفات الناقصة
COUNTS=(7 286 200 176 120 165 206 75 129 109 123 111 43 52 99 128 111 110 98 135 112 78 118 64 77 227 93 88 69 60 34 30 73 54 45 83 182 88 75 85 54 53 89 59 37 35 38 29 18 45 60 49 62 55 78 96 29 22 24 13 14 11 11 18 12 12 30 52 52 44 28 28 20 56 40 31 50 40 46 42 29 19 36 25 22 17 19 26 30 20 15 21 11 8 8 19 5 8 8 11 11 8 3 9 5 4 7 3 6 3 5 4 5 6)

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$OUT_DIR"
: > "$TMP/list.txt"
: > "$TMP/failed.txt"

if [ -n "${SURAHS:-}" ]; then LIST="$SURAHS"; PARTIAL=1; else LIST="$(seq 1 114)"; PARTIAL=0; fi
EXPECTED=0
for s in $LIST; do
  n=${COUNTS[$((s-1))]}
  for a in $(seq 1 "$n"); do printf "%03d%03d\n" "$s" "$a" >> "$TMP/list.txt"; EXPECTED=$((EXPECTED+1)); done
done
echo "الملفات المطلوبة: $EXPECTED  |  المصدر: $BASE_URL"

convert_one() {
  id="$1"
  out="$OUT_DIR/$id.opus"
  part="$OUT_DIR/$id.opus.part"
  [ -s "$out" ] && return 0          # مكتمل سابقاً (يُستأنف من حيث توقف)
  mp3="$TMP/$id.mp3"
  for try in 1 2 3 4 5; do
    if curl -fsSL --connect-timeout 20 --max-time 120 --retry 2 --retry-all-errors -o "$mp3" "$BASE_URL/$id.mp3" && [ -s "$mp3" ]; then break; fi
    rm -f "$mp3"; sleep $((try * 3))
  done
  if [ ! -s "$mp3" ]; then return 0; fi
  # نكتب إلى ملف مؤقت ثم ننقله: الانقطاع لا يترك ملف opus ناقصاً
  if ffmpeg -nostdin -loglevel error -y -i "$mp3" -c:a libopus -b:a 18k -ac 1 -ar 16000 -application voip -f ogg "$part" && [ -s "$part" ]; then
    mv -f "$part" "$out"
  else
    rm -f "$part"
  fi
  rm -f "$mp3"
}
export -f convert_one
export OUT_DIR BASE_URL TMP

# ننظف أي ملفات مؤقتة ناقصة من تشغيل سابق منقطع
find "$OUT_DIR" -name '*.part' -delete 2>/dev/null || true

missing_list() { while read -r id; do [ -s "$OUT_DIR/$id.opus" ] || echo "$id"; done < "$TMP/list.txt"; }

for pass in $(seq 1 "$PASSES"); do
  missing_list > "$TMP/todo.txt"
  M=$(wc -l < "$TMP/todo.txt")
  [ "$M" -eq 0 ] && break
  echo "الجولة $pass/$PASSES: متبقٍ $M ملف"
  P=$JOBS; [ "$pass" -gt 1 ] && P=3     # نخفف الضغط في إعادة المحاولة لتفادي الحجب
  xargs -a "$TMP/todo.txt" -P "$P" -I{} bash -c 'convert_one {}'
done
missing_list > "$TMP/failed.txt"

DONE=$(find "$OUT_DIR" -name '*.opus' | wc -l)
echo "تم تحويل: $DONE / $EXPECTED"
du -sh "$OUT_DIR" | sed 's/^/الحجم: /'
if [ -s "$TMP/failed.txt" ]; then echo "ملفات فاشلة:"; sort -u "$TMP/failed.txt" | head -20; fi
# نفشل الخطوة إذا نقص أكثر من 1% في التشغيل الكامل
if [ "$PARTIAL" = "0" ] && [ "$DONE" -lt $((EXPECTED * 99 / 100)) ]; then
  echo "::error::عدد الملفات الصوتية ناقص ($DONE من $EXPECTED)"; exit 1
fi
exit 0
