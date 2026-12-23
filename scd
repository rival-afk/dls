#!/usr/bin/env bash
#
# scd — загрузчик треков с SoundCloud (см. scd -h).
# Файлы создаются в текущей папке: название, обложка, метаданные.

set -euo pipefail

CACHE_DIR="$HOME/.cache/scd"
mkdir -p "$CACHE_DIR"
rm -f "$CACHE_DIR/meta.json" "$CACHE_DIR"/meta_cover*.jpg

# --- самообновление с GitHub (отключается: DLS_UPDATE=0) ----------------------
self_update() {
    [ "${DLS_UPDATE:-1}" = "1" ] || return 0
    local tmp="$CACHE_DIR/.update"
    curl -fsSL --max-time 10 "https://raw.githubusercontent.com/rival-afk/dls/main/scd" -o "$tmp" 2>/dev/null || { rm -f "$tmp"; return 0; }
    [ -s "$tmp" ] && [ "$(head -c 2 "$tmp")" = "#!" ] || { rm -f "$tmp"; return 0; }
    local shebang interp
    shebang=$(head -n 1 "$0" 2>/dev/null || true)
    interp="${shebang#\#!}"
    interp="${interp%% *}"   # первый токен: #!/usr/bin/env bash → /usr/bin/env
    # install.sh может подставить локальный путь к bash — сравниваем тело без
    # первой строки. Но если локальный шебанг не работает на этой системе
    # (например, термуксовый на Debian), файл всё равно надо заменить.
    if [[ "$shebang" == \#!* && -x "$interp" ]] \
        && [ "$(tail -n +2 "$tmp")" = "$(tail -n +2 "$0")" ]; then
        rm -f "$tmp"; return 0
    fi
    bash -n "$tmp" 2>/dev/null || { rm -f "$tmp"; return 0; }
    # Сохраняем рабочий локальный шебанг.
    if [[ "$shebang" == \#!* && -x "$interp" ]]; then
        { printf '%s\n' "$shebang"; tail -n +2 "$tmp"; } > "$tmp.new" && mv -f "$tmp.new" "$tmp"
    fi
    if mv "$tmp" "$0" 2>/dev/null; then
        chmod 755 "$0" 2>/dev/null || true
        echo "⟳ scd обновлён с GitHub — перезапускаюсь…"
        # $0 может быть windows-путём вида C:\... — env такой не найдёт.
        # Перезапускаем через bash, который понимает и его, и unix-пути.
        local self="$0"
        case "$self" in
            */*|*\\*) ;;
            *) self="./$self" ;;
        esac
        export DLS_UPDATE=0
        exec bash "$self" "$@"
    fi
    rm -f "$tmp"
}
self_update "$@"

# --- автообновление зависимостей (yt-dlp, jq, ffmpeg; отключается: DLS_LIBS_UPDATE=0) ---

# pip в активном venv не принимает --user; на Debian/Ubuntu с PEP 668 нужен
# --break-system-packages. Выбираем рабочий вариант, не подавляя ошибку молча.
python_in_venv() {
    python3 -c 'import sys; sys.exit(0 if sys.prefix != sys.base_prefix else 1)' 2>/dev/null
}

pip_install() {
    if python_in_venv; then
        python3 -m pip install -q --upgrade "$@" 2>/dev/null
    elif python3 -m pip install --user -q --upgrade "$@" 2>/dev/null; then
        return 0
    elif python3 -m pip install --user -q --upgrade --break-system-packages "$@" 2>/dev/null; then
        return 0
    else
        python3 -m pip install -q --upgrade --break-system-packages "$@" 2>/dev/null
    fi
}

# Официальный standalone-бинарь yt-dlp не зависит от pip / venv / PEP 668 / apt
# и несёт в себе curl_cffi (impersonation для TikTok/YouTube). Android и Windows
# обрабатываются другими ветками (pkg / yt-dlp.exe).
install_standalone_ytdlp() {
    local asset dir tmp
    case "$(uname -s)" in
        Linux)
            [[ "$(uname -o 2>/dev/null)" == "Android" ]] && return 1
            case "$(uname -m)" in
                aarch64|arm64) asset="yt-dlp_linux_aarch64" ;;
                armv7l|armv6l) asset="yt-dlp_linux_armv7l" ;;
                *)             asset="yt-dlp_linux" ;;
            esac ;;
        Darwin)
            case "$(uname -m)" in
                arm64) asset="yt-dlp_macos_arm64" ;;
                *)     asset="yt-dlp_macos" ;;
            esac ;;
        *) return 1 ;;
    esac
    case ":$PATH:" in
        *":$HOME/.local/bin:"*) dir="$HOME/.local/bin" ;;
        *) dir="$CACHE_DIR/bin"; export PATH="$dir:$PATH" ;;
    esac
    mkdir -p "$dir" 2>/dev/null || return 1
    [[ -w "$dir" ]] || return 1
    tmp="$dir/.yt-dlp.new.$$"
    if curl -fsSL --max-time 180 \
        "https://github.com/yt-dlp/yt-dlp/releases/latest/download/$asset" -o "$tmp" 2>/dev/null; then
        chmod +x "$tmp" 2>/dev/null || { rm -f "$tmp"; return 1; }
        if mv -f "$tmp" "$dir/yt-dlp" 2>/dev/null; then
            echo "✓ yt-dlp обновлён (standalone: $asset)"
            return 0
        fi
    fi
    rm -f "$tmp"
    return 1
}

# yt-dlp нужна curl_cffi для impersonation (обход JS-челленджей TikTok/YouTube).
# Спрашиваем сам yt-dlp (не python import), чтобы не ругаться зря на standalone-
# сборки, где зависимость уже вшита в бинарник. yt-dlp перечисляет цели
# curl_cffi и когда её нет — с пометкой "(unavailable)".
impersonation_ready() {
    yt-dlp --list-impersonate-targets 2>/dev/null | grep -i 'curl_cffi' | grep -qv 'unavailable'
}

ensure_impersonation() {
    [ "${DLS_LIBS_UPDATE:-1}" = "1" ] || return 0
    command -v yt-dlp >/dev/null 2>&1 || return 0
    local stamp="$CACHE_DIR/.impersonate_ok"
    [[ -f "$stamp" ]] && return 0
    if impersonation_ready; then
        touch "$stamp" 2>/dev/null || true
        return 0
    fi
    echo "⟳ yt-dlp: нет impersonation (curl_cffi) — ставлю зависимость…"
    pip_install curl_cffi || true
    if ! impersonation_ready; then
        # В active venv / под PEP 668 / с apt-версией yt-dlp pip может не
        # сработать — standalone-бинарь решает и версию, и curl_cffi сразу.
        install_standalone_ytdlp || true
    fi
    if impersonation_ready; then
        echo "✓ impersonation доступен (curl_cffi)"
        touch "$stamp" 2>/dev/null || true
    else
        echo "⚠ curl_cffi не установлен — часть сайтов может падать на JS-челлендже (pip install curl_cffi)" >&2
    fi
}
# yt-dlp: самая критичная зависимость; проверяем версию при каждом запуске
# (один лёгкий запрос), т.к. -U у apt/standalone-сборок может молча ничего не
# сделать. Порядок: -U → Windows exe → standalone (Linux/macOS) → pip → pkg/brew.
update_ytdlp() {
    command -v yt-dlp >/dev/null 2>&1 || return 0
    local ytdlp_now ytdlp_after latest ytdlp_bin target exe_tmp
    ytdlp_now=$(yt-dlp --version 2>/dev/null || true)
    latest=$(curl -fsSL --max-time 10 "https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest" 2>/dev/null \
        | python3 -c 'import json,sys; print(json.load(sys.stdin).get("tag_name",""))' 2>/dev/null || true)
    [[ -n "$latest" && "$latest" != "$ytdlp_now" ]] || return 0
    echo "⟳ yt-dlp: ${ytdlp_now:-?} → $latest"

    # 1) штатное обновление самого yt-dlp
    yt-dlp -U >/dev/null 2>&1 || true
    ytdlp_after=$(yt-dlp --version 2>/dev/null || true)

    # 2) Windows/standalone: качаем официальный exe напрямую с GitHub
    if [[ "$ytdlp_after" != "$latest" ]]; then
        ytdlp_bin=$(command -v yt-dlp 2>/dev/null || true)
        target=""
        if [[ -n "$ytdlp_bin" && -f "$ytdlp_bin" ]]; then
            target="$ytdlp_bin"
        elif [[ -n "$ytdlp_bin" && -f "$ytdlp_bin.exe" ]]; then
            target="$ytdlp_bin.exe"
        fi
        case "$(uname -s)" in
            MINGW*|MSYS*|CYGWIN*)
                if [[ -n "$target" && -w "$target" ]]; then
                    exe_tmp="$CACHE_DIR/yt-dlp.exe.new"
                    if curl -fsSL --max-time 120 \
                        "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe" \
                        -o "$exe_tmp" 2>/dev/null; then
                        chmod +x "$exe_tmp" 2>/dev/null || true
                        if mv -f "$exe_tmp" "$target" 2>/dev/null; then
                            echo "✓ yt-dlp обновлён (exe с GitHub)"
                        else
                            rm -f "$exe_tmp"
                        fi
                    else
                        rm -f "$exe_tmp"
                    fi
                fi
                ;;
        esac
        ytdlp_after=$(yt-dlp --version 2>/dev/null || true)
    fi

    # 3) Linux/macOS: официальный standalone (обход apt / PEP 668 / active venv,
    #    в комплекте curl_cffi)
    if [[ "$ytdlp_after" != "$latest" ]]; then
        install_standalone_ytdlp || true
        ytdlp_after=$(yt-dlp --version 2>/dev/null || true)
    fi

    # 4) pip: с default-экстра, чтобы вместе с yt-dlp пришли solver'ы EJS
    if [[ "$ytdlp_after" != "$latest" ]]; then
        if pip_install 'yt-dlp[default]'; then
            ytdlp_after=$(yt-dlp --version 2>/dev/null || true)
            [[ "$ytdlp_after" == "$latest" ]] && echo "✓ yt-dlp обновлён через pip"
        fi
    fi

    # 5) pkg / brew
    if [[ "$ytdlp_after" != "$latest" ]]; then
        if command -v pkg >/dev/null 2>&1 && pkg upgrade -y yt-dlp >/dev/null 2>&1; then
            echo "✓ yt-dlp обновлён через pkg"
        elif command -v brew >/dev/null 2>&1 && brew upgrade yt-dlp >/dev/null 2>&1; then
            echo "✓ yt-dlp обновлён через brew"
        fi
        ytdlp_after=$(yt-dlp --version 2>/dev/null || true)
    fi

    if [[ "$ytdlp_after" == "$latest" ]]; then
        echo "✓ yt-dlp: $ytdlp_after"
    else
        echo "⚠ yt-dlp остался ${ytdlp_after:-?} (актуальный $latest) — часть сайтов может не скачиваться" >&2
        echo "  обнови вручную: yt-dlp -U  или  python3 -m pip install -U 'yt-dlp[default]'" >&2
    fi
}

update_libs() {
    [ "${DLS_LIBS_UPDATE:-1}" = "1" ] || return 0
    local stamp now age last
    stamp="$CACHE_DIR/.libs_check"
    now=$(date +%s)
    if [[ -f "$stamp" ]]; then
        last=$(cat "$stamp" 2>/dev/null || echo 0)
        case "$last" in (*[!0-9]*|'') last=0 ;; esac
        age=$(( now - last ))
        [ "$age" -lt 86400 ] && return 0
    fi
    echo "$now" > "$stamp" 2>/dev/null || true

    update_ytdlp

    # --- jq: pkg/brew, либо статический бинарь (если текущий можно перезаписать)
    if command -v jq >/dev/null 2>&1; then
        local jq_now jq_latest
        jq_now=$(jq --version 2>/dev/null | sed 's/^jq-//' || true)
        jq_latest=$(curl -fsSL --max-time 10 "https://api.github.com/repos/jqlang/jq/releases/latest" 2>/dev/null \
            | python3 -c 'import json,sys; print(json.load(sys.stdin).get("tag_name",""))' 2>/dev/null || true)
        jq_latest=${jq_latest#jq-}
        if [[ -n "$jq_latest" && -n "$jq_now" && "$jq_latest" != "$jq_now" ]]; then
            if command -v pkg >/dev/null 2>&1; then
                pkg upgrade -y jq >/dev/null 2>&1 && echo "✓ jq обновлён через pkg" || true
            elif command -v brew >/dev/null 2>&1; then
                brew upgrade jq >/dev/null 2>&1 && echo "✓ jq обновлён через brew" || true
            else
                local jq_bin asset new
                jq_bin=$(command -v jq)
                asset=""
                case "$(uname -s)" in
                    Linux*)
                        case "$(uname -m)" in
                            aarch64|arm64) asset="jq-linux-arm64" ;;
                            *)             asset="jq-linux-amd64" ;;
                        esac
                        ;;
                    Darwin*)                asset="jq-macos-amd64" ;;
                    MINGW*|MSYS*|CYGWIN*)   asset="jq-windows-amd64.exe" ;;
                esac
                if [[ -n "$asset" && -w "$jq_bin" ]]; then
                    new="${jq_bin}.new.$$"
                    if curl -fsSL --max-time 30 "https://github.com/jqlang/jq/releases/latest/download/$asset" -o "$new" 2>/dev/null; then
                        chmod +x "$new" 2>/dev/null
                        if mv "$new" "$jq_bin" 2>/dev/null; then
                            echo "✓ jq обновлён до $("$jq_bin" --version 2>/dev/null || echo "$jq_latest")"
                        else
                            rm -f "$new"
                        fi
                    else
                        rm -f "$new"
                    fi
                else
                    echo "⚠ jq $jq_latest доступен — текущий только для чтения/системный, обнови вручную." >&2
                fi
            fi
        fi
    fi

    # --- ffmpeg: обновляем только статическую сборку из нашей папки (раз в неделю)
    local ff_dir="$HOME/.local/share/dls/ffmpeg"
    local ff_bin=""
    [[ -f "$ff_dir/ffmpeg.exe" ]] && ff_bin="$ff_dir/ffmpeg.exe"
    [[ -z "$ff_bin" && -f "$ff_dir/ffmpeg" ]] && ff_bin="$ff_dir/ffmpeg"
    if [[ -n "$ff_bin" ]]; then
        local ff_stamp ff_now ff_last
        ff_stamp="$CACHE_DIR/.ffmpeg_check"
        ff_now=$(date +%s)
        ff_last=$(cat "$ff_stamp" 2>/dev/null || echo 0)
        case "$ff_last" in (*[!0-9]*|'') ff_last=0 ;; esac
        if (( ff_now - ff_last >= 604800 )); then
            echo "$ff_now" > "$ff_stamp" 2>/dev/null || true
            echo "⟳ Обновляю ffmpeg (статическая сборка BtbN)…"
            local zip tmp bin f dest
            zip="$CACHE_DIR/ffmpeg.zip"
            tmp="$CACHE_DIR/_ffmpeg_tmp"
            if curl -fsSL --max-time 600 "https://github.com/BtbN/FFmpeg-Builds/releases/latest/download/ffmpeg-master-latest-win64-gpl.zip" -o "$zip" 2>/dev/null; then
                rm -rf "$tmp"; mkdir -p "$tmp"
                if command -v powershell.exe >/dev/null 2>&1; then
                    powershell.exe -NoProfile -Command "Expand-Archive -Force '$zip' '$tmp'" >/dev/null 2>&1 || true
                elif command -v unzip >/dev/null 2>&1; then
                    unzip -qo "$zip" -d "$tmp" >/dev/null 2>&1 || true
                fi
                bin=$(find "$tmp" -maxdepth 3 -type d -name bin 2>/dev/null | head -n 1)
                if [[ -n "$bin" ]]; then
                    for f in "$bin"/*; do
                        dest="$ff_dir/${f##*/}"
                        mv -f "$dest" "$dest.old" 2>/dev/null || true
                        if ! cp -f "$f" "$dest" 2>/dev/null; then
                            mv -f "$dest.old" "$dest" 2>/dev/null || true
                        else
                            rm -f "$dest.old"
                        fi
                    done
                    echo "✓ ffmpeg обновлён"
                else
                    echo "⚠ не удалось распаковать ffmpeg" >&2
                fi
                rm -rf "$tmp"; rm -f "$zip"
            else
                echo "⚠ не удалось скачать ffmpeg" >&2
            fi
        fi
    fi
}
update_libs
ensure_impersonation


show_help() {
    cat <<'EOF'
scd — загрузчик треков с SoundCloud

Использование:
  scd                       спросить URL
  scd <URL>                 скачать mp3 (обложка + метаданные)
  scd <любой текст>         из текста вырезается всё до https:// — можно
                            вставлять шаринг SoundCloud целиком, даже если
                            URL приклеен к словам. Если shell съел ссылку
                            как комментарий (в шаринге есть #), scd достаёт
                            её из последней записи истории команд.

Флаги:
  -m, --metadata <SRC>      название файла, теги и обложку взять из <SRC>
                            (ссылка на SoundCloud/YouTube, аудио/видеофайл
                            или картинка)
  -h, --help                эта справка

Плейлисты:
  сет (soundcloud.com/artist/sets/...), профиль soundcloud.com/artist,
  лайки soundcloud.com/artist/likes — скачиваются построчно, каждый трек
  отдельным mp3 в текущую папку. Вложенные сеты внутри профиля тоже
  скачиваются построчно. Треки, требующие SoundCloud Go+/DRM или
  недоступные, пропускаются с предупреждением.

  Обложка и теги каждого трека берутся с самого SoundCloud;
  -m к плейлисту не применяется (все треки получили бы одно имя).

Переменные окружения:
  SCD_COOKIES               путь к cookies.txt для yt-dlp
                            (приватные треки, «оригинальное» качество)

Примеры:
  scd https://soundcloud.com/artist/track
  scd https://soundcloud.com/artist/track -m ./track.mp3
  scd https://soundcloud.com/artist/sets/my-set
  scd Listen to track by artist on #SoundCloudhttps://on.soundcloud.com/abc123

Обложка обрезается от одноцветных полей по краям и встраивается в файл,
после чего её временные файлы удаляются.
EOF
}

COOKIES_FILE="${SCD_COOKIES:-$HOME/projects/scd/cookies.txt}"
META_SRC_PATH=""

is_soundcloud() {
    [[ "$1" =~ (^|://)([a-z0-9-]+\.)*soundcloud\.com/ ]]
}

is_playlist() {
    local url="$1"
    [[ "$url" == *"/sets/"* ]] && return 0
    [[ "$url" =~ soundcloud\.com/[^/?#]+/(likes|tracks|albums|playlists|reposts|popular-tracks|following|followers|history)(/|$|\?|#) ]] && return 0
    [[ "$url" =~ soundcloud\.com/(discover|charts|stream)(/|$|\?|#) ]] && return 0
    # профиль: только имя исполнителя, без конкретного трека/сета
    [[ "$url" =~ ^https?://(www\.|m\.)?soundcloud\.com/[^/?#]+/?$ ]] && return 0
    return 1
}

expand_short_url() {
    local url="$1"
    [[ "$url" == *on.soundcloud.com/* ]] || { printf '%s\n' "$url"; return 0; }
    local out
    out=$(curl -sSIL --max-time 15 -o /dev/null -w '%{url_effective}' "$url" 2>/dev/null || true)
    if [[ -n "$out" && "$out" != *on.soundcloud.com* ]]; then
        printf '%s\n' "$out"
    else
        printf '%s\n' "$url"
    fi
}

# Обрезает всё до ссылки: "Listen ... #SoundCloudhttps://on.soundcloud.com/x"
# превращается в "https://on.soundcloud.com/x". Без ссылки — код 1.
extract_url() {
    local text="$1" url

    case "$text" in
        *https://*) url="https://${text#*https://}" ;;
        *http://*)  url="http://${text#*http://}" ;;
        *) return 1 ;;
    esac

    url="${url%% *}"
    url="${url%%$'\t'*}"
    url="${url%%$'\n'*}"
    url="${url%%$'\r'*}"
    [[ -n "${url#*://}" ]] || return 1
    printf '%s\n' "$url"
}

# Последняя запись истории (zsh дописывает её до запуска команды).
# Нужна, когда shell съел хвост строки как комментарий (# в шаринге SoundCloud).
last_history_command() {
    local f="" cand
    for cand in "${HISTFILE:-}" "$HOME/.zsh_history" \
                "$HOME/.local/share/zsh/history" "$HOME/.bash_history"; do
        [[ -n "$cand" && -r "$cand" && -s "$cand" ]] || continue
        f="$cand"
        break
    done
    [[ -n "$f" ]] || return 1

    # берём только если файл дописан только что (то есть там текущая команда)
    local now mtime
    now=$(date +%s)
    mtime=$(stat -c %Y "$f" 2>/dev/null || echo 0)
    (( now - mtime <= 60 )) || return 1

    tail -c 16384 "$f" 2>/dev/null | awk '
        { line[NR] = $0 }
        END {
            s = 1
            for (i = NR; i >= 1; i--) {
                if (line[i] ~ /^: [0-9]+:[0-9]+;/) { s = i; break }
                if (line[i] ~ /^#[0-9]+$/ && i < NR) { s = i + 1; break }
            }
            for (i = s; i <= NR; i++) print line[i]
        }' \
        | sed -e ':a' -e 'N' -e '$!ba' \
              -e 's/^: [0-9][0-9]*:[0-9][0-9]*;//' \
              -e 's/\\\n/ /g' -e 's/\\\(.\)/\1/g'
}

url_from_history() {
    local need="${1:-}" cmd
    cmd=$(last_history_command) || return 1
    cmd="${cmd//$'\r'/}"
    [[ "$cmd" =~ ^scd([[:space:]]|$) ]] || return 1
    # запись должна относиться к текущему запуску, а не к прошлому
    [[ -z "$need" || "$cmd" == *"$need"* ]] || return 1
    extract_url "$cmd"
}

fetch_playlist() {
    local url="$1"
    local err="$CACHE_DIR/.playlist.err"
    local args=(--flat-playlist -J)
    [[ -f "$COOKIES_FILE" ]] && args+=(--cookies "$COOKIES_FILE")
    if ! yt-dlp "${args[@]}" "$url" 2>"$err"; then
        sed 's/^/  /' "$err" >&2 || true
        rm -f "$err"
        return 1
    fi
    rm -f "$err"
}

trim_thumbnail() {
    local img="$1"
    python3 -c "
import sys
try:
    from PIL import Image
except ImportError:
    print('⚠ нет Pillow (PIL) — обрезку обложки пропускаю', file=sys.stderr)
    sys.exit(1)

def is_solid(col_pixels, tol=3):
    r0, g0, b0 = col_pixels[0]
    return all(abs(r - r0) <= tol and abs(g - g0) <= tol and abs(b - b0) <= tol
               for r, g, b in col_pixels)

def skip_cover():
    print('⚠ обложка пустая/битая — обрезку пропускаю', file=sys.stderr)
    sys.exit(1)

# Битая или пустая обложка не должна ломать встраивание (без traceback).
try:
    img = Image.open(sys.argv[1])
    w, h = img.size
    if w < 1 or h < 1:
        skip_cover()
    img = img.convert('RGB')
    px = img.load()
    cols = [[px[x, y] for y in range(h)] for x in range(w)]
except Exception:
    skip_cover()

left = 0
while left < w and is_solid(cols[left]):
    left += 1

right = w - 1
while right > left and is_solid(cols[right]):
    right -= 1

# Одноцветная обложка: обрезались бы все столбцы и PIL бы упал с
# 'cannot write empty image'. В таком случае оставляем оригинал.
if right > left and (left > 0 or right < w - 1):
    img = img.crop((left, 0, right + 1, h))

out = sys.argv[1].rsplit('.', 1)[0] + '_trimmed.jpg'
try:
    img.save(out, 'JPEG', quality=95)
except Exception:
    skip_cover()
print(out)
" "$img"
}

has_meta() {
    [[ -s "$CACHE_DIR/meta.json" ]]
}

meta_get() {
    jq -r --arg k "$1" '.[$k] // empty' "$CACHE_DIR/meta.json" 2>/dev/null || true
}

meta_cover() {
    if [[ -f "$CACHE_DIR/meta_cover.jpg" ]]; then
        echo "$CACHE_DIR/meta_cover.jpg"
    fi
}

rename_to_meta() {
    local file="$1"
    has_meta || { echo "$file"; return; }
    local title
    title=$(meta_get title)
    [[ -n "$title" ]] || { echo "$file"; return; }

    title="${title//\//}"
    local dir ext target
    dir=$(dirname "$file")
    ext="${file##*.}"

    # защита от "Название.mp3.mp3":
    # убираем любое медиа-расширение в конце названия
    local media_ext='mp3|mp4|m4a|webm|opus|ogg|oga|flac|wav|aac|mkv|mov|avi|jpg|jpeg|png|webp'
    if [[ "${title,,}" =~ \.($media_ext)$ ]]; then
        title="${title%.*}"
    fi
    [[ -n "$title" ]] || { echo "$file"; return; }

    target="$dir/$title.$ext"
    if [[ "$target" == "$file" ]]; then
        echo "$file"
        return
    fi
    # не затираем сам файл-источник метаданных
    if [[ -n "${META_SRC_PATH:-}" && "$target" == "$META_SRC_PATH" ]]; then
        echo "$file"
        return
    fi
    mv -f "$file" "$target" 2>/dev/null && echo "$target" || echo "$file"
}

finalize() {
    local file="$1"
    local cover="${2:-}"
    local tmp="${file}.tmp.${file##*.}"
    local -a md=()

    if has_meta; then
        local key src
        for key in title artist album album_artist track genre; do
            src=$(meta_get "$key")
            [[ -n "$src" ]] && md+=(-metadata "$key=$src")
        done
        src=$(meta_get release_year)
        [[ -n "$src" ]] && md+=(-metadata "date=$src")
    fi

    if [[ -n "$cover" && -s "$cover" && -f "$file" ]]; then
        ffmpeg -y -i "$file" -i "$cover" \
            -map 0:a -map 1:v -c:a copy -c:v copy \
            -id3v2_version 3 -disposition:v:0 attached_pic \
            -metadata:s:v title="Album cover" \
            -metadata:s:v comment="Cover (front)" \
            ${md[@]+"${md[@]}"} \
            "$tmp" 2>/dev/null || true
    elif [[ ${#md[@]} -gt 0 ]]; then
        ffmpeg -y -i "$file" -c copy ${md[@]+"${md[@]}"} "$tmp" 2>/dev/null || true
    else
        return 0
    fi

    if [[ ! -s "$tmp" && ${#md[@]} -gt 0 ]]; then
        # обложка не встроилась (битая/пустая) — сохраняем хотя бы метаданные
        ffmpeg -y -i "$file" -c copy ${md[@]+"${md[@]}"} "$tmp" 2>/dev/null || true
    fi

    if [[ -f "$tmp" ]]; then
        mv -f "$tmp" "$file"
    else
        rm -f "$tmp"
    fi
}

meta_from() {
    local src="$1"
    local out="$CACHE_DIR/meta.json"
    local cover="$CACHE_DIR/meta_cover.jpg"
    rm -f "$out" "$cover"

    if [[ -f "$src" ]]; then
        ffprobe -v quiet -print_format json -show_format "$src" 2>/dev/null \
            | jq '{
                title: .format.tags.title,
                artist: .format.tags.artist,
                album: .format.tags.album,
                album_artist: .format.tags.album_artist,
                track: .format.tags.track,
                release_year: .format.tags.date,
                genre: .format.tags.genre
            } | with_entries(select(.value != null and .value != ""))' > "$out"

        ffmpeg -y -i "$src" -an -c:v copy "$cover" 2>/dev/null || rm -f "$cover"
        if [[ -s "$cover" ]]; then
            jq --arg c "$cover" '. + {thumbnail: $c}' "$out" > "$out.tmp" \
                && mv "$out.tmp" "$out"
        fi
    else
        # источник может быть где угодно (в т.ч. YouTube) — ютубовские опции не мешают
        local args=(
            --skip-download -J
            --js-runtimes node
            --remote-components ejs:github
            --extractor-args 'youtube:player_client=web_embedded'
        )
        [[ -f "$COOKIES_FILE" ]] && args+=(--cookies "$COOKIES_FILE")
        yt-dlp "${args[@]}" "$src" 2>/dev/null | jq '{
            title, artist, album, album_artist, track, track_number,
            release_year, genre, thumbnail, thumbnails
        } | with_entries(select(.value != null))' > "$out"

        local thumb_url
        thumb_url=$(jq -r '.thumbnail // (.thumbnails | last | .url) // empty' "$out" 2>/dev/null || true)
        if [[ -n "$thumb_url" ]]; then
            ffmpeg -y -i "$thumb_url" -frames:v 1 -q:v 2 "$cover" 2>/dev/null \
                || curl -fsSL --max-time 30 "$thumb_url" -o "$cover" 2>/dev/null \
                || rm -f "$cover"
        fi
    fi

    [[ -s "$out" ]]
}

prepare_meta() {
    local src="$1"
    [[ -n "$src" ]] || return 1
    if meta_from "$src"; then
        return 0
    fi
    rm -f "$CACHE_DIR/meta.json" "$CACHE_DIR"/meta_cover*.jpg
    return 1
}

dedupe_ext() {
    local ext="$1"
    local f
    shopt -s nullglob
    for f in *."$ext"."$ext"; do
        mv -f "$f" "${f%."$ext"}"
    done
    shopt -u nullglob
}

resolve_cover() {
    local file="$1"
    local raw=""
    if has_meta; then
        raw=$(meta_cover)
    else
        # обложка пишется yt-dlp с тем же именем, что и трек
        local base="${file%.mp3}"
        if [[ -f "$base.jpg" ]]; then
            raw="$base.jpg"
        else
            raw=$(new_covers | head -n 1 || true)
        fi
    fi
    [[ -n "$raw" && -s "$raw" ]] || return 0

    local trimmed
    trimmed=$(trim_thumbnail "$raw" || true)
    if [[ -n "$trimmed" && -s "$trimmed" ]]; then
        rm -f "$raw"
        printf '%s\n' "$trimmed"
    elif [[ -s "$raw" ]]; then
        printf '%s\n' "$raw"
    fi
}

# Снапшот: какие jpg/webp лежат в папке до запуска yt-dlp (временные штампы —
# ненадёжный способ: совпавшая с маркером секунда делает файл «не новее»).
snapshot_covers() {
    find "$PWD" -maxdepth 1 \( -name '*.jpg' -o -name '*.webp' \) -print 2>/dev/null | sort \
        > "$CACHE_DIR/.covers_before"
}

# Обложки текущего запуска: появившиеся после снапшота (или новее маркера).
new_covers() {
    if [[ -f "$CACHE_DIR/.covers_before" ]]; then
        find "$PWD" -maxdepth 1 \( -name '*.jpg' -o -name '*.webp' \) -print 2>/dev/null | sort \
            | comm -13 "$CACHE_DIR/.covers_before" - 2>/dev/null
        return 0
    fi
    [[ -f "$CACHE_DIR/.marker" ]] || return 0
    find "$PWD" -maxdepth 1 \( -name '*.jpg' -o -name '*.webp' \) \
        -newer "$CACHE_DIR/.marker" -print 2>/dev/null
}

clean_thumbnail() {
    # обложки текущего запуска после встраивания в файл не нужны — удаляем
    local f
    while IFS= read -r f; do
        [[ -n "$f" && "$f" != "${META_SRC_PATH:-}" ]] && rm -f "$f"
    done < <(new_covers)
    rm -f "$CACHE_DIR/meta_cover.jpg" "$CACHE_DIR/meta_cover_trimmed.jpg" \
        "$CACHE_DIR/.covers_before"
}

locate_output() {
    local ext="$1"
    local f=""

    if [[ -f "$CACHE_DIR/.lastfile" ]]; then
        f=$(grep -E "\.${ext}\$" "$CACHE_DIR/.lastfile" 2>/dev/null | tail -n 1 || true)
    fi
    if [[ -z "$f" || ! -f "$f" ]]; then
        f=$(find "$PWD" -maxdepth 1 -name "*.${ext}" -newer "$CACHE_DIR/.marker" -print 2>/dev/null | head -n 1 || true)
    fi
    printf '%s\n' "$f"
}

download_track() {
    local url="$1"
    echo
    echo "▶ Скачиваю (mp3): $url"

    local args=(
        -x
        --audio-format mp3
        --audio-quality 0
        --embed-metadata
        --no-playlist
        --newline
        --print-to-file after_move:filepath "$CACHE_DIR/.lastfile"
        -o '%(title)s.%(ext)s'
    )
    if ! has_meta; then
        args+=(--write-thumbnail --convert-thumbnails jpg)
    fi
    [[ -f "$COOKIES_FILE" ]] && args+=(--cookies "$COOKIES_FILE")
    rm -f "$CACHE_DIR/.lastfile"
    snapshot_covers
    touch "$CACHE_DIR/.marker"
    if ! yt-dlp "${args[@]}" "$url"; then
        echo "✖ Не удалось скачать (mp3): $url" >&2
        clean_thumbnail
        return 1
    fi

    local new
    new=$(locate_output mp3)
    if [[ -z "$new" ]]; then
        # yt-dlp мог оставить только обложку (например, если mp3 не создался)
        clean_thumbnail
        echo "✓ Готово (mp3 в текущей папке)."
        return
    fi

    if has_meta; then
        new=$(rename_to_meta "$new")
        dedupe_ext mp3
        [[ -f "$new" ]] || new=$(locate_output mp3)
        [[ -n "$new" && -f "$new" ]] || { clean_thumbnail; echo "✓ Готово (mp3 в текущей папке)."; return; }
    fi

    local cover
    cover=$(resolve_cover "$new" || true)
    echo "▶ Встраиваю обложку и метаданные..."
    finalize "$new" "$cover"
    [[ -n "$cover" ]] && rm -f "$cover"
    clean_thumbnail
    dedupe_ext mp3

    echo "✓ Сохранено: $new"
}

entry_title() {
    local url="$1"
    local title="$2"
    if [[ -n "$title" ]]; then
        printf '%s\n' "$title"
    else
        # у сетов в плоском списке названия нет — берём из адреса
        local slug="${url%%\?*}"
        slug="${slug%/}"
        slug="${slug##*/}"
        printf '%s\n' "${slug//-/ }"
    fi
}

download_playlist() {
    local url="$1"
    local depth="${2:-0}"
    echo
    echo "▶ Обнаружен плейлист, получаю список треков..."
    local json
    json=$(fetch_playlist "$url") || {
        echo "✖ Не удалось получить плейлист"
        return 1
    }

    local count
    count=$(echo "$json" | jq '.entries | length' 2>/dev/null || echo 0)
    [[ "$count" =~ ^[0-9]+$ ]] || count=0

    if [[ "$count" -eq 0 ]]; then
        echo "✖ Плейлист пуст или недоступен"
        return 1
    fi

    local name
    name=$(echo "$json" | jq -r '.title // empty' 2>/dev/null || true)
    [[ -n "$name" ]] && echo "▶ $name"
    echo "▶ Найдено треков: $count"
    echo

    local i=1 ok=0 fail=0
    while IFS=$'\t' read -r track_url title; do
        [[ -n "$track_url" ]] || continue
        echo "[$i/$count] $(entry_title "$track_url" "$title")"
        if download "$track_url" "$((depth + 1))"; then
            ok=$((ok + 1))
        else
            fail=$((fail + 1))
            echo "⚠ Пропущен: $(entry_title "$track_url" "$title")" >&2
        fi
        i=$((i + 1))
    done < <(echo "$json" | jq -r '.entries[] | [(.webpage_url // .url // ""), (.title // "")] | @tsv' 2>/dev/null)

    echo
    if (( fail > 0 )); then
        echo "✓ Плейлист: загружено $ok из $count (пропущено $fail)"
    else
        echo "✓ Плейлист загружен: $count треков"
    fi
}

download() {
    local url="$1"
    local depth="${2:-0}"
    url=$(expand_short_url "$url")

    if is_playlist "$url"; then
        if (( depth >= 3 )); then
            echo "✖ Вложенных плейлистов слишком много, пропускаю: $url" >&2
            return 1
        fi
        if has_meta; then
            echo "⚠ -m не применяется к плейлисту (все треки получили бы одно имя)," >&2
            echo "  скачиваю с метаданными с SoundCloud" >&2
rm -f "$CACHE_DIR/meta.json" "$CACHE_DIR"/meta_cover*.jpg
        fi
        download_playlist "$url" "$depth"
    else
        download_track "$url"
    fi
}

if (( $# >= 1 )); then
    url=""
    meta_src=""
    text=""
    pos=()

    while (( $# > 0 )); do
        case "$1" in
            -h|--help)
                show_help
                exit 0
                ;;
            -m|--metadata)
                if (( $# < 2 )); then
                    echo "✖ После $1 нужен источник метаданных (URL или файл)" >&2
                    exit 1
                fi
                meta_src="$2"
                shift 2
                ;;
            -*)
                echo "✖ Неизвестный флаг: $1" >&2
                exit 1
                ;;
            *)
                pos+=("$1")
                shift
                ;;
        esac
    done

    # весь ввод целиком: и чистый URL, и текст шаринга со вклеенной ссылкой
    text="${pos[*]}"

    if [[ -z "${text// /}" ]]; then
        echo "✖ Укажи URL: scd <URL> [-m <SRC>]" >&2
        echo "  (scd -h — подробная справка)" >&2
        exit 1
    fi

    if url=$(extract_url "$text"); then
        if (( ${#pos[@]} > 1 )) || [[ "$text" != "$url" ]]; then
            echo "▶ Нашёл ссылку: $url"
        fi
    elif (( ${#pos[@]} == 1 )) && [[ -f "$text" ]]; then
        url="$text"
    elif url=$(url_from_history "$text"); then
        echo "▶ Ссылку съел shell (комментарий #), нашёл её в истории: $url"
    else
        echo "✖ В тексте не нашёл ссылку:" >&2
        echo "  $text" >&2
        echo "  (вставь саму ссылку или закавычь текст)" >&2
        exit 1
    fi

    if ! is_soundcloud "$url" && [[ ! -f "$url" ]]; then
        echo "⚠ Похоже, это не ссылка SoundCloud: $url" >&2
    fi

    if [[ -n "$meta_src" ]]; then
        if [[ -f "$meta_src" ]]; then
            META_SRC_PATH="$(cd "$(dirname "$meta_src")" && pwd)/$(basename "$meta_src")"
        fi
        echo "▶ Беру метаданные и обложку из: $meta_src"
        if ! prepare_meta "$meta_src"; then
            echo "✖ Не удалось получить метаданные, продолжаю без них" >&2
        fi
    fi

    download "$url"
    exit 0
fi

echo "scd — загрузчик треков с SoundCloud (mp3 + обложка + метаданные)"
echo "Пустая строка — выход. Ctrl+C — прервать загрузку."
echo

while :; do
    printf 'Вставь URL или текст со ссылкой: '
    read -r line || true
    line="${line//[$'\r\n']/}"
    if [[ -z "$line" ]]; then
        echo "Пока!"
        exit 0
    fi
    if url=$(extract_url "$line"); then
        [[ "$line" != "$url" ]] && echo "▶ Нашёл ссылку: $url"
    elif [[ -f "$line" ]]; then
        url="$line"
    else
        echo "✖ В тексте не нашёл ссылку, попробуй ещё раз" >&2
        continue
    fi
    download "$url" || true
done
