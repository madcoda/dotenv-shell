#!/bin/sh
# dotenv-shell — MIT License, Jason Leung and contributors.
# Internal names beginning with dotenv__ are reserved.

dotenv__error() {
    printf 'dotenv: %s:%s: %s\n' "$dotenv__file" "$dotenv__line" "$1" >&2
    return 1
}

dotenv__name() {
    case $1 in
        ''|[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_]*|*[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_]*)
            return 1
            ;;
    esac
}

# Some shell variables evaluate assignments or change shell execution behavior.
# Bash and Zsh also give user variables non-scalar attributes; reject these
# before either indirect lookup or assignment, even when preserving their value.
dotenv__variable() {
    case $1 in
        dotenv__*) dotenv__error 'reserved variable name'; return 1 ;;
        BASH*|EUID|UID|PPID|SHELLOPTS|POSIXLY_CORRECT|RANDOM|SRANDOM|SECONDS|LINENO|HISTCMD|OPTIND|OPTARG|IFS|PS[0-4]|PROMPT_COMMAND|GLOBIGNORE)
            dotenv__error 'shell-special variables are unsupported'; return 1 ;;
    esac
    if [ "$dotenv__shell" = zsh ]; then
        # Zsh's (P) follows the name in $1 and (t) returns only its type.
        # Keep this expansion inside eval so other shells can parse the file.
        eval 'dotenv__attributes=${(Pt)1-}' || return 1
        case $dotenv__attributes in
            *readonly*|integer*|float*|array*|association*)
                dotenv__error 'typed or readonly shell variables are unsupported'
                return 1
                ;;
        esac
    elif [ "$dotenv__shell" = bash ]; then
        # Optional Bash builtin, used only when running in Bash.
        # shellcheck disable=SC3044
        if dotenv__declaration=$(command declare -p "$1" 2>/dev/null); then
            dotenv__attributes=${dotenv__declaration#declare }
            dotenv__attributes=${dotenv__attributes%% *}
            case $dotenv__attributes in
                *[aAirn]*)
                    dotenv__error 'typed or readonly shell variables are unsupported'
                    return 1
                    ;;
            esac
        fi
    else
        case ${dotenv__readonly-} in
            *"|$1|"*)
                dotenv__error 'typed or readonly shell variables are unsupported'
                return 1
                ;;
        esac
    fi
}

dotenv__trim_left() {
    dotenv__text=${dotenv__text#"${dotenv__text%%[!" $dotenv__tab"]*}"}
}

dotenv__trim_right() {
    dotenv__text=${dotenv__text%"${dotenv__text##*[!" $dotenv__tab"]}"}
}

# Consume a variable reference after '$'. Only validated identifiers enter eval;
# variable values are expanded once as data, never parsed as shell source.
dotenv__expand() {
    dotenv__name=
    case $dotenv__text in
        '{'*)
            dotenv__text=${dotenv__text#?}
            case $dotenv__text in
                *'}'*)
                    dotenv__name=${dotenv__text%%\}*}
                    dotenv__text=${dotenv__text#*\}}
                    ;;
                *) dotenv__error 'unclosed variable reference'; return 1 ;;
            esac
            dotenv__name "$dotenv__name" || {
                dotenv__error 'expected a variable name; substitution operators are unsupported'
                return 1
            }
            ;;
        [ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_]*)
            while :; do
                case $dotenv__text in
                    [ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_]*)
                        dotenv__char=${dotenv__text%"${dotenv__text#?}"}
                        dotenv__name=$dotenv__name$dotenv__char
                        dotenv__text=${dotenv__text#?}
                        ;;
                    *) break ;;
                esac
            done
            ;;
        *) dotenv__value=$dotenv__value'$'; return 0 ;;
    esac
    dotenv__variable "$dotenv__name" || return 1
    dotenv__reference=
    eval 'dotenv__reference=${'"$dotenv__name"'-}'
    dotenv__value=$dotenv__value$dotenv__reference
}

dotenv__value() {
    dotenv__trim_left
    dotenv__mode=unquoted
    dotenv__value=
    dotenv__closed=0
    case $dotenv__text in
        \"*) dotenv__mode=double; dotenv__text=${dotenv__text#?} ;;
        \'*) dotenv__mode=single; dotenv__text=${dotenv__text#?} ;;
    esac
    case $dotenv__mode in
        single)
            case $dotenv__text in
                *\'*)
                    dotenv__value=${dotenv__text%%\'*}
                    dotenv__text=${dotenv__text#*\'}
                    dotenv__closed=1
                    ;;
            esac
            ;;
        double)
            while [ -n "$dotenv__text" ]; do
                dotenv__chunk=${dotenv__text%%[\"\\\$]*}
                if [ -n "$dotenv__chunk" ]; then
                    dotenv__value=$dotenv__value$dotenv__chunk
                    dotenv__text=${dotenv__text#"$dotenv__chunk"}
                    continue
                fi
                dotenv__char=${dotenv__text%"${dotenv__text#?}"}
                dotenv__text=${dotenv__text#?}
                case $dotenv__char in
                    \") dotenv__closed=1; break ;;
                    \\)
                        case $dotenv__text in
                            \"*|\\*|'$'*)
                                dotenv__char=${dotenv__text%"${dotenv__text#?}"}
                                dotenv__text=${dotenv__text#?}
                                dotenv__value=$dotenv__value$dotenv__char
                                ;;
                            *) dotenv__value=$dotenv__value\\ ;;
                        esac
                        ;;
                    '$') dotenv__expand || return 1 ;;
                esac
            done
            ;;
        unquoted)
            dotenv__previous=
            dotenv__pending=
            while [ -n "$dotenv__text" ]; do
                dotenv__chunk=${dotenv__text%%[" $dotenv__tab#\$"]*}
                if [ -n "$dotenv__chunk" ]; then
                    dotenv__value=$dotenv__value$dotenv__pending$dotenv__chunk
                    dotenv__pending=
                    dotenv__previous=x
                    dotenv__text=${dotenv__text#"$dotenv__chunk"}
                    continue
                fi
                dotenv__char=${dotenv__text%"${dotenv__text#?}"}
                dotenv__text=${dotenv__text#?}
                case $dotenv__char in
                    '#')
                        case $dotenv__previous in
                            ''|' '|"$dotenv__tab") break ;;
                        esac
                        dotenv__value=$dotenv__value$dotenv__pending'#'
                        dotenv__pending=
                        dotenv__previous='#'
                        ;;
                    ' '|"$dotenv__tab")
                        dotenv__pending=$dotenv__pending$dotenv__char
                        dotenv__previous=$dotenv__char
                        ;;
                    '$')
                        dotenv__value=$dotenv__value$dotenv__pending
                        dotenv__pending=
                        dotenv__previous='$'
                        dotenv__expand || return 1
                        ;;
                esac
            done
            ;;
    esac
    if [ "$dotenv__mode" != unquoted ]; then
        [ "$dotenv__closed" = 1 ] || {
            dotenv__error 'unclosed quote (multiline values are unsupported)'
            return 1
        }
        dotenv__trim_left
        case $dotenv__text in
            ''|'#'*) ;;
            *) dotenv__error 'unexpected text after closing quote'; return 1 ;;
        esac
    fi
}

# Emit a shell single-quoted string. Quotes within the value are escaped, so
# dotenv_load can evaluate these generated assignments without evaluating data.
dotenv__quote() {
    dotenv__rest=$1
    printf "'"
    while :; do
        case $dotenv__rest in
            *\'*)
                printf '%s' "${dotenv__rest%%\'*}" "'\\''"
                dotenv__rest=${dotenv__rest#*\'}
                ;;
            *) printf "%s'" "$dotenv__rest"; break ;;
        esac
    done
}

dotenv__is_zsh() {
    [ -n "${ZSH_EVAL_CONTEXT-}" ] && (eval '[ -n "${(t)ZSH_EVAL_CONTEXT}" ]') 2>/dev/null
}

# All parsing state and intermediate exports stay in this subshell.
dotenv__emit() (
    dotenv__override=$1
    shift
    dotenv__seen='|'
    dotenv__readonly='|'
    # Identify the shell once, before file assignments can affect detection.
    if dotenv__is_zsh; then
        dotenv__shell='zsh'
    elif [ -n "${BASH_VERSINFO-}" ]; then
        dotenv__shell='bash'
    else
        dotenv__shell='sh'
        dotenv__ro_list=$(readonly -p 2>/dev/null || :)
        if [ -n "$dotenv__ro_list" ]; then
            dotenv__nl=$(printf '\nX')
            dotenv__nl=${dotenv__nl%X}
            while :; do
                case $dotenv__ro_list in
                    *"$dotenv__nl"*)
                        dotenv__ro_line=${dotenv__ro_list%%"$dotenv__nl"*}
                        dotenv__ro_list=${dotenv__ro_list#*"$dotenv__nl"}
                        ;;
                    *)
                        dotenv__ro_line=$dotenv__ro_list
                        dotenv__ro_list=
                        ;;
                esac
                case $dotenv__ro_line in
                    'readonly '*|'typeset -'*r*' '*)
                        dotenv__ro_line=${dotenv__ro_line%%=*}
                        dotenv__ro_line=${dotenv__ro_line##* }
                        if dotenv__name "$dotenv__ro_line"; then
                            dotenv__readonly=$dotenv__readonly$dotenv__ro_line'|'
                        fi
                        ;;
                esac
                [ -n "$dotenv__ro_list" ] || break
            done
        fi
    fi
    dotenv__tab=$(printf '\t')
    dotenv__cr=$(printf '\r')
    for dotenv__file do
        dotenv__line=0
        if [ ! -f "$dotenv__file" ] || [ ! -r "$dotenv__file" ]; then
            dotenv__error 'file not found or unreadable'
            return 1
        fi
        while IFS= read -r dotenv__text || [ -n "$dotenv__text" ]; do
            dotenv__line=$((dotenv__line + 1))
            dotenv__text=${dotenv__text%"$dotenv__cr"}
            dotenv__trim_left
            case $dotenv__text in
                ''|'#'*) continue ;;
                'export '*|"export$dotenv__tab"*)
                    dotenv__rest=${dotenv__text#export}
                    dotenv__rest=${dotenv__rest#"${dotenv__rest%%[!" $dotenv__tab"]*}"}
                    case $dotenv__rest in
                        '='*) ;;
                        *) dotenv__text=$dotenv__rest ;;
                    esac
                    ;;
            esac
            case $dotenv__text in
                *=*)
                    dotenv__rhs=${dotenv__text#*=}
                    dotenv__text=${dotenv__text%%=*}
                    dotenv__trim_right
                    dotenv__key=$dotenv__text
                    ;;
                *) dotenv__error 'expected NAME=value'; return 1 ;;
            esac
            dotenv__name "$dotenv__key" || {
                dotenv__error 'invalid variable name'; return 1
            }
            dotenv__variable "$dotenv__key" || return 1
            dotenv__text=$dotenv__rhs
            dotenv__trim_right
            dotenv__value || return 1
            if [ "$dotenv__override" = 0 ]; then
                case $dotenv__seen in
                    *"|$dotenv__key|"*) ;;
                    *)
                        dotenv__exists=
                        eval 'dotenv__exists=${'"$dotenv__key"'+yes}'
                        if [ "$dotenv__exists" = yes ]; then
                            eval 'dotenv__value=${'"$dotenv__key"'-}'
                        else
                            dotenv__seen=$dotenv__seen$dotenv__key'|'
                        fi
                        ;;
                esac
            fi
            export "$dotenv__key=$dotenv__value"
            # With set -k, an unquoted NAME= leaves a bare export that prints
            # the environment. Quote the complete argument, including the key.
            printf 'export '
            dotenv__quote "$dotenv__key=$dotenv__value"
            printf '\n'
        done < "$dotenv__file"
    done
)

# No globals or shell options are changed by loading, except requested exports.
# Command substitution is inside a quoted argument, preserving trailing newlines
# in values. Failure is checked before evaluating any assignments.
dotenv__apply() {
    case $1 in
        0) eval "$2" ;;
        *) return 1 ;;
    esac
}

dotenv_load() {
    case $#:${1-} in
        0:) set -- 0 ;;
        1:--override) set -- 1 ;;
        *) printf 'dotenv: usage: dotenv_load [--override]\n' >&2; return 2 ;;
    esac
    if [ -n "${DOTENV_DEFAULT-}" ]; then
        set -- "$1" "$DOTENV_DEFAULT" "${DOTENV_FILE:-.env}"
    else
        set -- "$1" "${DOTENV_FILE:-.env}"
    fi
    # The assignment's status must be preserved without a global variable.
    # Run a small subshell that emits a status argument followed by quoted data.
    eval "$(
        if dotenv__output=$(dotenv__emit "$@"); then
            printf 'dotenv__apply 0 '
            dotenv__quote "$dotenv__output"
        else
            printf 'dotenv__apply 1 '
            dotenv__quote ''
        fi
    )"
}

dotenv__main() {
    case ${1-} in
        --help|-h)
            printf '%s\n' 'Usage: dotenv [--override] [--] command [args...]' \
                'Load DOTENV_DEFAULT, then DOTENV_FILE (default: .env).' \
                'Existing environment values win unless --override is used.' \
                'Options: --help, --version, --override, --'
            return 0
            ;;
        --version) printf '%s\n' 'dotenv-shell 1.0.0'; return 0 ;;
    esac
    dotenv__override_arg=0
    if [ "${1-}" = --override ]; then
        dotenv__override_arg=1
        shift
    fi
    case ${1-} in
        --) shift ;;
        -*) printf 'dotenv: unknown option\n' >&2; return 2 ;;
    esac
    [ "$#" -gt 0 ] || {
        printf 'dotenv: expected a command; see --help\n' >&2
        return 2
    }
    if [ "$dotenv__override_arg" = 1 ]; then
        dotenv_load --override || return 1
    else
        dotenv_load || return 1
    fi
    # Dash treats -- as a command name. Probe with lookup disabled so the
    # probe cannot run a program named --. Zsh requires a command to probe.
    case $1 in
        -*)
            # shellcheck disable=SC3038,SC2123
            if dotenv__is_zsh || (PATH=/dev/null && exec --) 2>/dev/null; then
                # shellcheck disable=SC3038
                exec -- "$@"
            fi
            ;;
    esac
    exec "$@"
}

# POSIX has no standard sourced-file indicator. Other shells rely on the
# executable name and DOTENV_SOURCE_ONLY when the caller has the same name.
if [ "${DOTENV_SOURCE_ONLY-}" != 1 ]; then
    case ${0##*/} in
        dotenv|dotenv.sh)
            if dotenv__is_zsh; then
                case $ZSH_EVAL_CONTEXT in
                    *:file*) return 0 ;;
                esac
            elif [ -n "${BASH_VERSINFO-}" ] && (return 0 2>/dev/null); then
                # In Bash, return succeeds when sourced even if $0 matches.
                return 0
            fi
            dotenv__main "$@"
            exit "$?"
            ;;
    esac
fi
