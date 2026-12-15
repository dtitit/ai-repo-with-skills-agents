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
#   .roo/agents         -> <rel>/agents
#   .roo/commands       -> <rel>/commands
# (.roo можно переименовать в .roocode через ROO_DIR.)
# Папки .agents, .opencode, .roo добавляются в .git/info/exclude.
#
# Использование:
#   ./setup-ai-env.sh              — все найденные репо (глубина до 3)
#   ./setup-ai-env.sh ../pr1       — только указанный репо
#   ./setup-ai-env.sh --unlink     — удалить симлинки и пустые папки (все)
#   ./setup-ai-env.sh ../pr1 --unlink — удалить в указанном репо
###############################################################################
set -euo pipefail

# ==================== Конфигурация ====================
ROO_DIR=".roo"               # имя папки Roo Code: .roo | .roocode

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

# ==================== Функции ====================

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

ensure_exclude() {
    local repo="$1" exclude_file="$repo/.git/info/exclude" entry
    mkdir -p "$repo/.git/info"
    touch "$exclude_file"
    for entry in ".agents/" ".opencode/" "$ROO_DIR/"; do
        if ! grep -qxF -- "$entry" "$exclude_file"; then
            printf '%s\n' "$entry" >> "$exclude_file"
            log_info "  exclude: добавлено '$entry'"
        fi
    done
}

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
    local repo="$1" agents_rel opencode_rel roo_rel
    agents_rel="$(relpath "$repo/.agents"    "$SOURCE_REPO")"
    opencode_rel="$(relpath "$repo/.opencode" "$SOURCE_REPO")"
    roo_rel="$(relpath "$repo/$ROO_DIR"      "$SOURCE_REPO")"

    create_one_link "$repo/.agents/skills"      "$agents_rel/skills"
    create_one_link "$repo/.opencode/agents"    "$opencode_rel/agents"
    create_one_link "$repo/.opencode/commands"  "$opencode_rel/commands"
    create_one_link "$repo/$ROO_DIR/agents"     "$roo_rel/agents"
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
    local repo="$1" agents_rel opencode_rel roo_rel
    agents_rel="$(relpath "$repo/.agents"    "$SOURCE_REPO")"
    opencode_rel="$(relpath "$repo/.opencode" "$SOURCE_REPO")"
    roo_rel="$(relpath "$repo/$ROO_DIR"      "$SOURCE_REPO")"

    remove_one_link "$repo/.agents/skills"      "$agents_rel/skills"
    remove_one_link "$repo/.opencode/agents"    "$opencode_rel/agents"
    remove_one_link "$repo/.opencode/commands"  "$opencode_rel/commands"
    remove_one_link "$repo/$ROO_DIR/agents"     "$roo_rel/agents"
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
if [[ ${#REPOS[@]} -eq 0 ]]; then
    log_warn "Git-репозитории не найдены в $PROJECT_DIR"
fi

mode="link"
[[ "$UNLINK" -eq 1 ]] && mode="unlink"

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
