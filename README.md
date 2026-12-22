<p align="center">
  <img src="assets/banner.svg" alt="dls — terminal downloaders" width="520">
</p>


# dls

Загрузчики мультимедиа для терминала: YouTube Music, TikTok, SoundCloud.

## Утилиты

| Команда | Описание |
|---------|----------|
| `ytd` | Загрузчик треков/видео с YouTube Music. mp3/mp4, обложка и метаданные, SponsorBlock по желанию (`-sb` / `SPONSORBLOCK=1`; по умолчанию выключен, чтобы не сдвигать таймкоды текста). Поддержка плейлистов, cookies (`YTD_COOKIES`), метаданные из любого источника (`-m`). |
| `ttd` | Загрузчик треков/видео с TikTok. mp3 (музыка) и mp4 (видео) с названием и метаданными как на TikTok. Короткие ссылки (`vt./vm.tiktok.com`) резолвит через публичный API. Cookies: `TTD_COOKIES` (default `~/projects/ttd/cookies.txt`, не обязателен). |
| `scd` | Загрузчик треков с SoundCloud. mp3 с обложкой и тегами. Понимает треки, сеты, профили и лайки — качает построчно. Можно вставлять «шаринг» целиком: текст вместе с URL (в шаринге есть `#`, который shell съедает как комментарий — `scd` достанет ссылку из истории команд). Cookies: `SCD_COOKIES` (default `~/projects/scd/cookies.txt`, не обязателен). |

Папки кэша: `~/.cache/ytd`, `~/.cache/ttd`, `~/.cache/scd`. Файлы создаются в текущей папке.

## Установка

```bash
curl -fsSL https://raw.githubusercontent.com/rival-afk/dls/main/install.sh | sh
```

Скрипт покажет список утилит и спросит, что установить. Без вопросов:

```bash
curl -fsSL https://raw.githubusercontent.com/rival-afk/dls/main/install.sh | sh -s -- ytd
curl -fsSL https://raw.githubusercontent.com/rival-afk/dls/main/install.sh | sh -s -- ytd ttd scd
# или всё сразу:
curl -fsSL https://raw.githubusercontent.com/rival-afk/dls/main/install.sh | sh -s -- all
```

Всю техническую работу установщик делает сам:

- ставит зависимости (`bash`, `ffmpeg`, `jq`, `python3`, `yt-dlp`) через доступный пакетный менеджер (`pkg`, `apt`, `dnf`/`yum`, `pacman`, `zypper`, `apk`, `brew`), `yt-dlp` — при отсутствии через `pip`;
- адаптирует шебанг скриптов под текущую систему (Termux → путь Termux, остальные → системный bash);
- кладёт исполняемые файлы в `~/.local/bin` (переопределяется `INSTALL_DIR`) и добавляет её в `PATH` (bash/zsh/profile, fish).

На Windows — отдельный установщик (PowerShell), работает в cmd / PowerShell / Git Bash:

```powershell
irm https://raw.githubusercontent.com/rival-afk/dls/main/install.ps1 | iex
```

Без вопросов (с аргументами при запуске через `iex`):

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/rival-afk/dls/main/install.ps1))) ytd scd
# или всё сразу:
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/rival-afk/dls/main/install.ps1))) all
```

Установщик сам:

- кладёт скрипты в `~\.local\bin` (переопределяется `INSTALL_DIR`) и создаёт рядом лаунчеры `ytd.cmd` / `ttd.cmd` / `scd.cmd` — так из cmd/PowerShell команды запускаются, а не открываются в блокноте;
- зависимости ищет в системе: bash (Git Bash — через `git` в PATH или стандартные места), `python3` — в PATH, если его нет, создаёт шим `python3`/`python3.cmd` поверх системного `python`; ffmpeg — в PATH или в `~\.local\share\dls\ffmpeg`; чего в системе не нашлось, скачает с официальных релизов (`jqlang`, `yt-dlp`, `BtbN/FFmpeg-Builds`, `git-for-windows`, `python.org`);
- добавляет `~\.local\bin` в пользовательский PATH и PATH для Git Bash (`~\.bashrc`).

Переменные `INSTALL_DIR`, `APP_DIR`, `BRANCH` работают так же, как в шелл-установщике.

## Автообновление

Скрипты сами обновляются: при каждом запуске сверяются с GitHub (raw, ветка `main`) и, если есть новая версия, подменяют себя на свежую и перезапускаются уже обновлёнными. Отключается переменной `DLS_UPDATE=0`:

```bash
DLS_UPDATE=0 ytd <URL> 1
```

Офлайн обновление не сработает — просто ничего не произойдёт.

## Автообновление зависимостей

При каждом запуске (не чаще раза в день) скрипты сверяют `yt-dlp` с последним релизом на GitHub и обновляют его при необходимости — сначала `yt-dlp -U`, потом `pip` (`--user`, затем `--break-system-packages`), в крайнем случае через `pkg`/`brew`. Отдельно (при каждом запуске, пока не установлен) проверяется `curl_cffi` — без этой зависимости yt-dlp не может impersonate браузер и TikTok падает с `no impersonate target is available`, а затем с `Unable to extract universal data for rehydration` даже на актуальной версии; скрипт спрашивает сам yt-dlp (поэтому standalone-сборки, где всё вшито, не получают ложных предупреждений) и ставит `curl_cffi` через `pip`, кэшируя успех в `.impersonate_ok`. `jq` обновляется через `pkg`/`brew`, а если jq — статический бинарь, который можно перезаписать, — скачивается новая версия с GitHub; если jq только для чтения/системный — честно сообщит, что обновить нужно вручную. Статическая сборка `ffmpeg` из `~/.local/share/dls/ffmpeg` (поставленная Windows-установщиком) перекачивается раз в неделю. Отключается переменной `DLS_LIBS_UPDATE=0`:

```bash
DLS_LIBS_UPDATE=0 ytd <URL> 1
```

Отдельно про yt-dlp в Termux: `yt-dlp -U` не умеет обновлять pkg-версию, поэтому скрипт пишет свежую в `~/.local/bin/yt-dlp` (через pip), она перекроет мейнтейнерскую — это и задумано.

## Прочее

- Временные обложки (`.jpg`/`.webp`) скрипты после встраивания в файл удаляют сами; удаление точное — по «снимку» папки до скачивания, чужие картинки в текущей папке не трогаются.
- TikTok периодически отдаёт страницу без данных сразу после JS-челленджа — `ttd` повторяет такую загрузку до 3 раз с паузой 2 с (остальные ошибки не повторяются).

## Использование

```bash
ytd                     # спросит URL и формат (1 — mp3, 2 — mp4)
ytd <URL> 1             # mp3 целиком (SponsorBlock по умолчанию выключен)
ytd <URL> 1 -sb         # то же, но вырезать спонсоры/интро/аутро через SponsorBlock
ttd <URL> 2             # mp4 с TikTok
scd <URL>               # mp3 с SoundCloud, можно вместе с текстом шаринга

# Ролики с подпиской/возрастным ограничением — cookies (не обязательно):
# "~/projects/ytd/cookies.txt" по умолчанию или переменная:
YTD_COOKIES=~/cookies.txt ytd <URL> 1
```

Ссылки из YouTube Music содержат `&` (`?v=...&list=...`, `&si=...`). В cmd.exe и bash `&` — разделитель команд, поэтому такую ссылку нужно брать в кавычки (или экранировать: `^&` в cmd, `\&` в bash):

```cmd
ytd "https://music.youtube.com/watch?v=xxxxxxx&list=OLAK5uy_yyyy" 1
```

Без кавычек cmd выполнит `&list=...` как отдельную команду (`'list' is not recognized`) и скачает только один ролик. Проще всего запустить `ytd` без аргументов и вставить ссылку в приглашение — там кавычки не нужны. Если оболочка разорвала URL на куски, но передала их скрипту (`list=...`, `si=...`), `ytd` склеит их обратно.

Справка: `ytd -h`, `scd -h` (у `ttd` — комментарии в начале скрипта).

## Переменные окружения

| Переменная | По умолчанию | Описание |
|------------|--------------|----------|
| `YTD_COOKIES` | `~/projects/ytd/cookies.txt` | cookies.txt для YouTube (не обязателен, используется только если файл есть) |
| `TTD_COOKIES` | `~/projects/ttd/cookies.txt` | cookies.txt для TikTok |
| `SCD_COOKIES` | `~/projects/scd/cookies.txt` | cookies.txt для SoundCloud |
| `INSTALL_DIR` | `~/.local/bin` | куда установщик кладёт скрипты |
| `BRANCH` | `main` | ветка репозитория для установки |
| `DLS_UPDATE` | `1` | поставь `0`, чтобы отключить автообновление самих скриптов с GitHub |
| `DLS_LIBS_UPDATE` | `1` | поставь `0`, чтобы отключить автообновление зависимостей (yt-dlp, jq, ffmpeg) |

## Примечания

- SponsorBlock в `ytd` выключен по умолчанию (вырезание сдвигает таймкоды и ломает синхронизацию текста). Включается флагом `-sb` / `--sponsorblock` или `SPONSORBLOCK=1`. Используется только чтение GET `/api/skipSegments` публичного API https://sponsor.ajay.app — ничего не отправляется и не голосуется. Если API недоступен, файл просто скачается без вырезания.
- Cookies (cookies.txt из браузера с расширением типа «Get cookies.txt») нужны только для частных/возрастных роликов — без них обычные скачиваются как есть.
- На macOS достаточно системного `bash`; в Alpine отсутствие `bash` установщик дотянет сам.
