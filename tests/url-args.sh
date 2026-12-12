#!/usr/bin/env bash
# Проверка разбора аргументов: "&" в URL, склейка разорванных оболочкой
# кусков и снятие лишних кавычек. Сеть не используется — yt-dlp заглушён.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin"
cat > "$TMP/bin/yt-dlp" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$YTDLP_LOG"
exit 1
STUB
chmod +x "$TMP/bin/yt-dlp"

export YTDLP_LOG="$TMP/calls.log"
export PATH="$TMP/bin:$PATH"

run_ytd() {
    DLS_UPDATE=0 DLS_LIBS_UPDATE=0 SPONSORBLOCK=0 YTD_COOKIES="$TMP/cookies.txt" \
        bash "$ROOT/ytd" "$@" >/dev/null 2>&1 || true
}

check() {
    local desc="$1" needle="$2"
    if grep -Fq -- "$needle" "$YTDLP_LOG"; then
        echo "ok   - $desc"
    else
        echo "FAIL - $desc (не найдено: $needle)" >&2
        cat "$YTDLP_LOG" >&2
        exit 1
    fi
    : > "$YTDLP_LOG"
}

run_ytd 'https://music.youtube.com/watch?v=X&list=Y' 1
check 'URL с & доходит до yt-dlp целиком' 'https://youtube.com/watch?v=X&list=Y'

run_ytd 'https://music.youtube.com/watch?v=X' 'list=Y' 1
check 'разорванный оболочкой URL склеивается обратно' 'https://youtube.com/watch?v=X&list=Y'

run_ytd '"https://music.youtube.com/watch?v=X&si=Z"' 1
check 'лишние кавычки вокруг URL снимаются' 'https://youtube.com/watch?v=X&si=Z'

run_ytd 'https://music.youtube.com/watch?v=X' '&list=Y' 1
check 'кусок с ведущим & тоже склеивается' 'https://youtube.com/watch?v=X&list=Y'

echo 'Все проверки пройдены.'
