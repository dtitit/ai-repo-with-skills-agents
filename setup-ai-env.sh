#!/usr/bin/env bash
###############################################################################
# setup-ai-env.sh — настройка окружения ИИ-ассистентов (OpenCode / Roo Code)
# Разместите внутри ai-repo-with-skills-agents/.
#
# В каждом целевом Git-репозитории под project/ (кроме скриптового репо)
# создаются относительные симлинки:
#   .agents/skills      -> <rel>/skills
#   .opencode/agents    -> <rel>/agents
#   .opencode/commands  -> <rel>/commands
#   .roomodes (корень)  -> <rel>/.roomodes   (генерируется из agents/*.md)
#   .roo/commands       -> <rel>/commands
# (.roo/agents больше НЕ создаётся — Roo Code не читает эту папку;
#  агентов для Roo Code доставляет сгенерированный .roomodes.)
# Папки .agents, .opencode, .roo + файл .roomodes добавляются в
# .git/info/exclude, чтобы не засорять git status и не трогать общий .gitignore.
#
# Использование:
#   ./setup-ai-env.sh              — все Git-репо (глубина до 3) + корень project/
#   ./setup-ai-env.sh ../pr1       — только указанный репо
#   ./setup-ai-env.sh --unlink     — удалить симлинки и пустые папки (все)
#   ./setup-ai-env.sh ../pr1 --unlink — удалить в указанном репо
###############################################################################
set -euo pipefail

# ==================== Конфигурация ====================
ROO_DIR=".roo"               # имя папки Roo Code: .roo | .roocode
ROOMODES_FILE=".roomodes"    # файл кастомных режимов Roo Code (генерируется)

# WSL: bash запущен из Linux, но ссылки нужны Windows-приложениям
# (opencode.exe и т.п.), которые не видят Linux-симлинки. Поэтому под WSL
# создаём Windows-junction'ы через cmd.exe mklink /J.
IS_WSL=0
if grep -qiE '(microsoft|wsl)' /proc/version 2>/dev/null; then
    IS_WSL=1
fi

# ==================== Директории ====================
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SOURCE_REPO="$SCRIPT_DIR"    # ai-repo-with-skills-agents

SOURCE_SUBDIRS=(skills agents commands)
for sub in "${SOURCE_SUBDIRS[@]}"; do
    if [[ ! -d "$SOURCE_REPO/$sub" ]]; then
        printf '[ERR]   исходная папка не найдена: %s\n' "$SOURCE_REPO/$sub" >&2
        exit 1
    fi
done

# ==================== Вспомогательные функции ====================

# Экранирование строки для JSON
json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/\\n}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\t'/\\t}"
    printf '%s' "$s"
}

# Обрезка по краям (пробелы/табы)
trim() {
    local s="$1"
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    printf '%s' "$s"
}

# Относительный путь от $1 к $2 (чистый bash, Linux + macOS)
relpath() {
    local from="$1" to="$2"
    local from_parts=() to_parts=()
    local IFS='/'
    read -ra from_parts <<< "$from"
    read -ra to_parts <<< "$to"

    local i=0
    while [[ $i -lt ${#from_parts[@]} && $i -lt ${#to_parts[@]} \
          && "${from_parts[$i]}" == "${to_parts[$i]}" ]]; do
        ((i++))
    done

    local rel="" j
    for ((j=i; j<${#from_parts[@]}; j++)); do rel="../$rel"; done
    for ((j=i; j<${#to_parts[@]}; j++)); do rel="${rel}${to_parts[$j]}/"; done
    rel="${rel%/}"
    [[ -z "$rel" ]] && rel="."
    printf '%s' "$rel"
}

log_info() { printf '[INFO]  %s\n' "$*"; }
log_ok()   { printf '[OK]    %s\n' "$*"; }
log_warn() { printf '[WARN]  %s\n' "$*" >&2; }
log_err()  { printf '[ERR]   %s\n' "$*" >&2; }
log_step() { printf '\n=== %s ===\n' "$*"; }

# ==================== Генерация .roomodes из agents/*.md ====================

# Читает файл агента OpenCode (markdown + frontmatter) и выводит одну JSON-запись
# режима Roo Code в stdout (без запятой в конце).
roomodes_entry() {
    local file="$1" slug desc line k v in_fm=0 body_started=0 body="" groups=()
    local has_edit=0 has_bash=0

    slug="$(basename "$file" .md)"

    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ $body_started -eq 1 ]]; then
            body+="${line}"$'\n'
            continue
        fi
        if [[ $in_fm -eq 0 ]]; then
            if [[ "$line" == "---" ]]; then in_fm=1; continue; fi
            continue
        fi
        if [[ "$line" == "---" ]]; then
            body_started=1
            continue
        fi
        # detect nested permission keys (edit, bash) for Roo group mapping
        if [[ "$line" =~ ^[[:space:]]*(edit|bash):[[:space:]]*$ ]]; then
            case "${BASH_REMATCH[1]}" in
                edit) has_edit=1 ;;
                bash) has_bash=1 ;;
            esac
        fi
        # frontmatter строка key: value (скалярные только)
        if [[ "$line" =~ ^([[:space:]]*)([^:]+):[[:space:]]*(.*)$ ]]; then
            k="$(trim "${BASH_REMATCH[2]}")"
            v="$(trim "${BASH_REMATCH[3]}")"
            if [[ -z "$v" ]]; then
                continue   # вложенные секции permission: — не скаляры
            fi
            case "$k" in
                description) desc="$v" ;;
            esac
        fi
    done < "$file"

    [[ -z "$desc" ]] && desc="$slug"

    # короткое имя режима из slug: business-analyst → Business analyst
    local name_raw="${slug//-/ }"
    local name="${name_raw^}"

    local esc_name esc_role esc_instr esc_desc esc_slug
    esc_slug="$(json_escape "$slug")"
    esc_name="$(json_escape "$name")"
    esc_desc="$(json_escape "$desc")"
    esc_role="$(json_escape "$body")"
    esc_instr="$(json_escape "$body")"

    # Roo Code валидные группы: read, edit, command, browser, mcp
    # OpenCode read/glob/grep/list → Roo "read"; edit → "edit"; bash → "command"
    local groups_json="[\"read\""
    [[ $has_edit -eq 1 ]] && groups_json+=",\"edit\""
    [[ $has_bash -eq 1 ]] && groups_json+=",\"command\""
    groups_json+="]"

    cat <<EOF
  {
    "slug": "$esc_slug",
    "name": "$esc_name",
    "roleDefinition": "$esc_role",
    "customInstructions": "$esc_instr",
    "description": "$esc_desc",
    "groups": $groups_json
  }
EOF
}

# Генерирует SOURCE_REPO/.roomodes из всех agents/*.md.
generate_roomodes() {
    local source_agents="$SOURCE_REPO/agents"
    local output="$SOURCE_REPO/$ROOMODES_FILE"
    local files=() f entry entries=() n=0 i

    if [[ ! -d "$source_agents" ]]; then
        log_warn "  generate_roomodes: нет папки $source_agents, пишу пустой .roomodes"
        printf '{"customModes":[]}\n' > "$output"
        return 0
    fi

    while IFS= read -r f; do
        [[ -n "$f" ]] && files+=("$f")
    done < <(find "$source_agents" -maxdepth 1 -name '*.md' -type f | sort)

    if [[ ${#files[@]} -eq 0 ]]; then
        printf '{"customModes":[]}\n' > "$output"
        log_info "  generate_roomodes: агентов не найдено, записан пустой .roomodes"
        return 0
    fi

    for f in "${files[@]}"; do
        entry="$(roomodes_entry "$f")"
        entries+=("$entry")
        ((n++)) || true
    done

    {
        printf '{"customModes":[\n'
        i=0
        for entry in "${entries[@]}"; do
            ((i++)) || true
            printf '%s' "$entry"
            [[ $i -lt $n ]] && printf ','
            printf '\n'
        done
        printf ']}\n'
    } > "$output"

    log_ok "  generate_roomodes: сгенерировано $n режимов в $output"
}

# ==================== Исключения ====================

ensure_exclude() {
    local repo="$1" exclude_file="$repo/.git/info/exclude" entry
    mkdir -p "$repo/.git/info"
    touch "$exclude_file"
    for entry in ".agents/" ".opencode/" "$ROO_DIR/" "$ROOMODES_FILE"; do
        if ! grep -qxF -- "$entry" "$exclude_file"; then
            printf '%s\n' "$entry" >> "$exclude_file"
            log_info "  exclude: добавлено '$entry'"
        fi
    done
}

# ==================== Симлинки / junctions ====================

create_junction() {
    local link="$1" target_abs="$2" win_link win_target
    win_link="$(wslpath -w "$(dirname "$link")")\\$(basename "$link")"
    win_target="$(wslpath -w "$target_abs")"

    if cmd.exe /c fsutil reparsepoint query "$win_link" >/dev/null 2>&1; then
        cmd.exe /c rmdir "$win_link" >/dev/null 2>&1 || true
    elif [[ -e "$link" || -L "$link" ]]; then
        log_warn "  пропуск (не junction): $link"
        return 0
    fi

    if cmd.exe /c mklink /J "$win_link" "$win_target" >/dev/null 2>&1; then
        log_ok "  создан junction: $link -> $target_abs"
    else
        log_err "  не удалось создать junction: $link"
    fi
}

remove_junction() {
    local link="$1" win_link
    win_link="$(wslpath -w "$(dirname "$link")")\\$(basename "$link")"
    if cmd.exe /c fsutil reparsepoint query "$win_link" >/dev/null 2>&1; then
        if cmd.exe /c rmdir "$win_link" >/dev/null 2>&1; then
            log_ok "  удалён junction: $link"
        fi
    fi
}

# create_file_link — для .roomodes (ФАЙЛ, не каталог).
# Под WSL не используем mklink /J (junction-to-file не работает — Windows
# не читает такой репарс-точка как файл). Копируем файл (пересоздаётся при
# каждом запуске). На нативном bash — обычный symlink.
create_file_link() {
    local link="$1" target="$2" link_dir target_abs win_link
    link_dir="$(dirname "$link")"
    mkdir -p "$link_dir"
    target_abs="$(realpath -m "$link_dir/$target")"

    # удаляем существующую ссылку/файл/junction (включая ошибочную directory junction)
    if [[ -e "$link" || -L "$link" ]]; then
        rm -f "$link" 2>/dev/null || true
        if [[ "$IS_WSL" -eq 1 ]]; then
            win_link="$(wslpath -w "$link")"
            cmd.exe /c rmdir "$win_link" >/dev/null 2>&1 || true
        fi
    fi

    if [[ "$IS_WSL" -eq 1 ]]; then
        if cp "$target_abs" "$link" 2>/dev/null; then
            log_ok "  скопирован .roomodes: $link"
        else
            log_err "  не удалось скопировать .roomodes: $link"
        fi
    else
        ln -sf "$target" "$link"
        log_ok "  создан symlink: $link -> $target"
    fi
}

remove_file_link() {
    local link="$1" win_link
    if [[ "$IS_WSL" -eq 1 ]]; then
        win_link="$(wslpath -w "$link")"
        cmd.exe /c rmdir "$win_link" >/dev/null 2>&1 || true
        cmd.exe /c del "$win_link" >/dev/null 2>&1 || true
        rm -f "$link" 2>/dev/null || true
        if [[ ! -e "$link" && ! -L "$link" ]]; then
            log_ok "  удалён .roomodes: $link"
        else
            log_warn "  не удалось удалить .roomodes: $link"
        fi
    else
        if [[ -L "$link" || -e "$link" ]]; then
            rm -f "$link"
            log_ok "  удалён .roomodes: $link"
        fi
    fi
}

create_one_link() {
    local link="$1" target="$2" link_dir current target_abs
    link_dir="$(dirname "$link")"
    mkdir -p "$link_dir"

    if [[ "$IS_WSL" -eq 1 ]]; then
        target_abs="$(realpath -m "$link_dir/$target")"
        create_junction "$link" "$target_abs"
        return 0
    fi

    if [[ -L "$link" ]]; then
        current="$(readlink "$link")"
        if [[ "$current" == "$target" ]]; then
            log_info "  symlink актуален: $link -> $target"
            return 0
        fi
        rm -f "$link"
    elif [[ -e "$link" ]]; then
        log_warn "  пропуск (не симлинк): $link"
        return 0
    fi

    ln -s "$target" "$link"
    log_ok "  создан symlink: $link -> $target"
}

create_links() {
    local repo="$1" rel agents_rel opencode_rel roo_rel
    rel="$(relpath "$repo" "$SOURCE_REPO")"
    agents_rel="$(relpath "$repo/.agents"    "$SOURCE_REPO")"
    opencode_rel="$(relpath "$repo/.opencode" "$SOURCE_REPO")"
    roo_rel="$(relpath "$repo/$ROO_DIR"      "$SOURCE_REPO")"

    create_one_link "$repo/.agents/skills"      "$agents_rel/skills"
    create_one_link "$repo/.opencode/agents"    "$opencode_rel/agents"
    create_one_link "$repo/.opencode/commands"  "$opencode_rel/commands"
    create_file_link "$repo/$ROOMODES_FILE"     "$rel/$ROOMODES_FILE"
    create_one_link "$repo/$ROO_DIR/commands"   "$roo_rel/commands"
}

remove_one_link() {
    local link="$1" target="$2" current
    if [[ "$IS_WSL" -eq 1 ]]; then
        remove_junction "$link"
        return 0
    fi
    if [[ -L "$link" ]]; then
        current="$(readlink "$link")"
        if [[ "$current" == "$target" ]]; then
            rm -f "$link"
            log_ok "  удалён symlink: $link"
        else
            log_warn "  пропуск (указывает на '$current', ожидалось '$target'): $link"
        fi
    elif [[ -e "$link" ]]; then
        log_warn "  пропуск (не симлинк): $link"
    fi
}

remove_links() {
    local repo="$1" rel agents_rel opencode_rel roo_rel
    rel="$(relpath "$repo" "$SOURCE_REPO")"
    agents_rel="$(relpath "$repo/.agents"    "$SOURCE_REPO")"
    opencode_rel="$(relpath "$repo/.opencode" "$SOURCE_REPO")"
    roo_rel="$(relpath "$repo/$ROO_DIR"      "$SOURCE_REPO")"

    remove_one_link "$repo/.agents/skills"      "$agents_rel/skills"
    remove_one_link "$repo/.opencode/agents"    "$opencode_rel/agents"
    remove_one_link "$repo/.opencode/commands"  "$opencode_rel/commands"
    remove_file_link "$repo/$ROOMODES_FILE"     "$rel/$ROOMODES_FILE"
    remove_one_link "$repo/$ROO_DIR/commands"   "$roo_rel/commands"

    local dir
    for dir in "$repo/.agents" "$repo/.opencode" "$repo/$ROO_DIR"; do
        if [[ -d "$dir" ]] && [[ -z "$(ls -A "$dir" 2>/dev/null)" ]]; then
            rmdir "$dir" 2>/dev/null && log_ok "  удалена пустая папка: $dir" \
                || log_info "  папка не удалена: $dir"
        fi
    done
}

process_repo() {
    local repo="$1" mode="$2"
    log_step "Репозиторий: $repo"

    if [[ ! -d "$repo/.git" ]]; then
        log_warn "  пропуск: не Git-репозиторий (нет .git)"
        return 0
    fi

    if [[ "$mode" == "unlink" ]]; then
        remove_links "$repo"
    else
        create_links "$repo"
        ensure_exclude "$repo"
    fi

    log_ok "  завершено: $repo"
}

# Корень PROJECT_DIR (umbrella, может не быть git-репо): настраиваем так же,
# чтобы агенты/скиллы были видны, когда opencode открыт на уровне project/.
process_root() {
    local mode="$1"
    log_step "Корень проекта: $PROJECT_DIR"
    if [[ "$mode" == "unlink" ]]; then
        remove_links "$PROJECT_DIR"
    else
        create_links "$PROJECT_DIR"
    fi
    log_ok "  завершено: $PROJECT_DIR"
}

# ==================== Аргументы ====================
UNLINK=0
TARGET_REPO=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --unlink|--clean) UNLINK=1; shift ;;
        --help|-h)
            echo "Использование: $0 [путь_к_репо] [--unlink|--clean]"
            echo "  без аргументов  — все Git-репо в $PROJECT_DIR (глубина до 3, кроме $SOURCE_REPO) + корень $PROJECT_DIR"
            echo "  путь_к_репо     — только указанный репо"
            echo "  --unlink        — удалить симлинки и пустые папки"
            exit 0
            ;;
        *) TARGET_REPO="$1"; shift ;;
    esac
done

# ==================== Сбор целевых репо ====================
REPOS=()

if [[ -n "$TARGET_REPO" ]]; then
    TARGET_REPO="$(cd "$TARGET_REPO" && pwd)"
    if [[ ! -d "$TARGET_REPO/.git" ]]; then
        log_err "не Git-репозиторий: $TARGET_REPO"
        exit 1
    fi
    REPOS=("$TARGET_REPO")
else
    while IFS= read -r gitdir; do
        [[ -n "$gitdir" ]] || continue
        found_repo="$(cd "$gitdir/.." && pwd)"
        if [[ "$found_repo" != "$SOURCE_REPO" ]]; then
            REPOS+=("$found_repo")
        fi
    done < <(find "$PROJECT_DIR" -maxdepth 4 -name .git -type d 2>/dev/null | sort -u)
fi

# Дедупликация с сохранением порядка
if [[ ${#REPOS[@]} -gt 0 ]]; then
    uniq=() seen=()
    for r in "${REPOS[@]}"; do
        skip=0
        for s in "${seen[@]}"; do [[ "$s" == "$r" ]] && skip=1 && break; done
        if [[ $skip -eq 0 ]]; then uniq+=("$r"); seen+=("$r"); fi
    done
    REPOS=("${uniq[@]}")
fi

# ==================== Выполнение ====================
mode="link"
[[ "$UNLINK" -eq 1 ]] && mode="unlink"

if [[ "$mode" == "link" ]]; then
    generate_roomodes
fi

log_info "Режим: $mode | Источник: $SOURCE_REPO | Репозиториев: ${#REPOS[@]}"

for r in "${REPOS[@]}"; do
    process_repo "$r" "$mode"
done

# Корень project/ настраиваем только при общем прогоне (без явного репо).
if [[ -z "$TARGET_REPO" ]]; then
    root_already=0
    for r in "${REPOS[@]}"; do [[ "$r" == "$PROJECT_DIR" ]] && root_already=1; done
    if [[ "$root_already" -eq 0 ]]; then
        process_root "$mode"
    fi
fi

log_ok "Готово. Обработано репозиториев: ${#REPOS[@]}"
