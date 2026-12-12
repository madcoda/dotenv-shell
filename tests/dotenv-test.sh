#!/bin/sh
# Fixtures and child shell programs intentionally contain literal expansions.
# shellcheck disable=SC2016
set -eu

# Run this same suite with sh, bash, dash, or BusyBox ash.
test_shell=${TEST_SHELL:-/bin/sh}
test_root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
test_file=$test_dir/test.env
test_count=0

run() {
    env -i PATH="$PATH" DOTENV_FILE="$test_file" \
        "$test_shell" "$test_root/dotenv.sh" "$@"
}

source_run() {
    env -i PATH="$PATH" DOTENV_FILE="$test_file" SCRIPT="$test_root/dotenv.sh" \
        "$test_shell" -c "$1" caller ignored-argument
}

expect() {
    test_label=$1
    test_expected=$2
    shift 2
    if test_actual=$("$@"); then
        if [ "$test_actual" = "$test_expected" ]; then
            test_count=$((test_count + 1))
            printf 'ok %s - %s\n' "$test_count" "$test_label"
            return
        fi
    fi
    printf 'FAIL: %s\nexpected: <%s>\nactual: <%s>\n' \
        "$test_label" "$test_expected" "${test_actual-}" >&2
    exit 1
}

reject() {
    test_label=$1
    shift
    if "$@" > "$test_dir/stdout" 2> "$test_dir/stderr"; then
        printf 'FAIL: %s unexpectedly succeeded\n' "$test_label" >&2
        exit 1
    fi
    [ ! -s "$test_dir/stdout" ] || {
        printf 'FAIL: %s wrote to stdout\n' "$test_label" >&2
        exit 1
    }
    test_count=$((test_count + 1))
    printf 'ok %s - %s\n' "$test_count" "$test_label"
}

expect 'original fixtures, defaults and interpolation' \
    'a=1 b=2 c=3|1 2 3 4|1 2 3 4|a=1 b=2 c=3 d=4|existing|still there|expected|expected|special(character' \
    env -i PATH="$PATH" TEST_EXISTING=existing DOTENV_FILE="$test_root/tests/.env" \
    DOTENV_DEFAULT="$test_root/tests/default.env" "$test_shell" "$test_root/dotenv.sh" \
    "$test_shell" -c 'printf "%s|%s|%s|%s|%s|%s|%s|%s|%s" "$TEST_UNQUOTED" "$TEST_SINGLE_QUOTED" "$TEST_DOUBLE_QUOTED" "$TEST_INTERPOLATION" "$TEST_EXISTING" "$TEST_NO_NEWLINE" "$TEST_DEFAULT_ENVFILE" "$TEST_DOTENV_OVERRIDES_DEFAULT" "$TEST_SPECIAL_CHARACTER"'

cat > "$test_file" <<'ENV'
  # comment

EMPTY=
SPACES =  a=1 b=2 c=3  # comment
HASH=hello#world
SINGLE='literal $PATH # \\ text'
DOUBLE="hello # world" # comment
APOSTROPHE=don't
PIPE=a|b; c & d > e
export EXPORTED = yes
export = literal-export
GLOB=*?[a-z]
ENV
expect 'whitespace, comments, quotes and metacharacters' \
    '|a=1 b=2 c=3|hello#world|literal $PATH # \\ text|hello # world|don'"'"'t|a|b; c & d > e|yes|literal-export|*?[a-z]' \
    run "$test_shell" -c 'printf "%s|%s|%s|%s|%s|%s|%s|%s|%s|%s" "$EMPTY" "$SPACES" "$HASH" "$SINGLE" "$DOUBLE" "$APOSTROPHE" "$PIPE" "$EXPORTED" "$export" "$GLOB"'

cat > "$test_file" <<'ENV'
BASE=hello
EXPANDED=$BASE/${BASE}/$UNSET
LITERAL='$BASE/${BASE}'
ESCAPED="a\"b\\c\$BASE"
WINDOWS=C:\Users\example
COMMAND=$(printf executed)
BACKTICK=`printf executed`
INJECTION="'; printf injected; #"
NESTED=$INJECTION
ENV
expect 'limited interpolation and literal shell syntax' \
    'hello/hello/|$BASE/${BASE}|a"b\c$BASE|C:\Users\example|$(printf executed)|`printf executed`|'"'; printf injected; #|'; printf injected; #" \
    run "$test_shell" -c 'printf "%s|%s|%s|%s|%s|%s|%s|%s" "$EXPANDED" "$LITERAL" "$ESCAPED" "$WINDOWS" "$COMMAND" "$BACKTICK" "$INJECTION" "$NESTED"'

printf 'FIRST=one\r\nSECOND=two' > "$test_file"
expect 'CRLF and no final newline' 'one|two' run "$test_shell" -c 'printf "%s|%s" "$FIRST" "$SECOND"'

printf 'VALUE=default\nDEFAULT_ONLY=yes\n' > "$test_dir/default.env"
printf 'VALUE=file\nEMPTY=file\nVALUE=later\nREFERENCE=$VALUE\n' > "$test_file"
expect 'existing environment and explicit empty value win' 'inherited||inherited|yes' \
    env -i PATH="$PATH" VALUE=inherited EMPTY= DOTENV_DEFAULT="$test_dir/default.env" \
    DOTENV_FILE="$test_file" "$test_shell" "$test_root/dotenv.sh" "$test_shell" \
    -c 'printf "%s|%s|%s|%s" "$VALUE" "$EMPTY" "$REFERENCE" "$DEFAULT_ONLY"'
expect 'later assignments and main file override defaults' 'later|yes' \
    env -i PATH="$PATH" DOTENV_DEFAULT="$test_dir/default.env" DOTENV_FILE="$test_file" \
    "$test_shell" "$test_root/dotenv.sh" "$test_shell" -c 'printf "%s|%s" "$VALUE" "$DEFAULT_ONLY"'
expect 'override replaces inherited values including empty' 'later|file|later' \
    env -i PATH="$PATH" VALUE=inherited EMPTY= DOTENV_DEFAULT="$test_dir/default.env" \
    DOTENV_FILE="$test_file" "$test_shell" "$test_root/dotenv.sh" --override -- \
    "$test_shell" -c 'printf "%s|%s|%s" "$VALUE" "$EMPTY" "$REFERENCE"'

printf 'VALUE=${REFERENCE}\n' > "$test_file"
test_reference=$(printf '  apostrophe\047 $(printf nope)\nsecond line\nX')
test_reference=${test_reference%X}
expect 'inherited values preserve whitespace, quotes and newlines' "<$test_reference>" \
    env -i PATH="$PATH" REFERENCE="$test_reference" DOTENV_FILE="$test_file" \
    "$test_shell" "$test_root/dotenv.sh" "$test_shell" -c 'printf "<%s>" "$VALUE"'

printf 'VALUE=loaded\n' > "$test_file"
expect 'sourcing defines loader without executing arguments or loading' 'caller|ignored-argument|unset' \
    source_run '. "$SCRIPT"; printf "%s|%s|%s" "$0" "$1" "${VALUE-unset}"'
expect 'loader preserves arguments, IFS, shell options and ordinary variables' 'ok' \
    source_run 'set -eu; set -- "first argument" "" third; key=original; value=original; temp=original; before=$-; before_ifs=$IFS; . "$SCRIPT"; dotenv_load; [ "$-" = "$before" ]; [ "$IFS" = "$before_ifs" ]; [ "$#" = 3 ]; [ "$1" = "first argument" ]; [ "$2" = "" ]; [ "$3" = third ]; [ "$key/$value/$temp" = original/original/original ]; [ "$VALUE" = loaded ]; printf ok'
expect 'loader preserves and exports existing shell values' 'original' \
    source_run 'VALUE=original; . "$SCRIPT"; dotenv_load; /bin/sh -c '\''printf %s "$VALUE"'\'
expect 'loader override and repeated calls' 'loaded' \
    source_run 'VALUE=original; . "$SCRIPT"; dotenv_load; dotenv_load --override; printf %s "$VALUE"'
expect 'source-only flag handles caller named dotenv' 'loaded|argument' \
    env -i PATH="$PATH" DOTENV_SOURCE_ONLY=1 SCRIPT="$test_root/dotenv.sh" DOTENV_FILE="$test_file" \
    "$test_shell" -c '. "$SCRIPT"; dotenv_load; printf "%s|%s" "$VALUE" "$1"' dotenv argument
reject 'loader rejects extra arguments' source_run '. "$SCRIPT"; dotenv_load --override extra'

printf 'GOOD=new\nINVALID-NAME=secret-value\n' > "$test_file"
expect 'failed load leaves environment untouched' 'old|1' \
    source_run 'GOOD=old; . "$SCRIPT"; if dotenv_load --override 2>/dev/null; then exit 1; else rc=$?; fi; printf "%s|%s" "$GOOD" "$rc"'
reject 'malformed file blocks command' run "$test_shell" -c 'printf command-ran'
case $(cat "$test_dir/stderr") in
    *"$test_file:2: invalid variable name"*) ;;
    *) printf 'FAIL: missing filename/line diagnostic\n' >&2; exit 1 ;;
esac
case $(cat "$test_dir/stderr") in
    *secret-value*) printf 'FAIL: secret leaked in diagnostic\n' >&2; exit 1 ;;
esac

for test_bad in '1BAD=secret' 'BAD-NAME=secret' '$(printf nope)=secret' \
    'dotenv__key=secret' 'NO_EQUALS' 'VALUE="unclosed' "VALUE='unclosed" \
    'VALUE="closed"garbage' 'VALUE=${MISSING' 'VALUE=${NAME:-fallback}' \
    'VALUE=$dotenv__key'; do
    printf '%s\n' "$test_bad" > "$test_file"
    reject "invalid syntax: $test_bad" run "$test_shell" -c 'printf command-ran'
done

for test_special in RANDOM SECONDS OPTIND IFS PS4 BASH_ENV; do
    printf '%s=%s\n' "$test_special" 'a[$(printf arithmetic-executed >&2)0]' > "$test_file"
    reject "shell-special assignment: $test_special" run --override "$test_shell" -c 'printf command-ran'
    case $(cat "$test_dir/stderr") in
        *arithmetic-executed*) printf 'FAIL: special variable evaluated or leaked its value\n' >&2; exit 1 ;;
    esac
done
if "$test_shell" -c '[ -n "${BASH_VERSION-}" ]'; then
    expect 'Bash sourcing with a matching $0 leaves arguments alone' '--version|unset' \
        env -i PATH="$PATH" DOTENV_FILE="$test_file" "$test_shell" -c \
        '. "$0"; printf "%s|%s" "$1" "${VALUE-unset}"' "$test_root/dotenv.sh" --version
    printf '%s\n' 'GOOD=new' 'POSIXLY_CORRECT=yes' > "$test_file"
    expect 'Bash rejects POSIXLY_CORRECT without changing options or variables' 'old' \
        source_run 'set +o posix; GOOD=old; . "$SCRIPT"; if dotenv_load --override 2>/dev/null || shopt -qo posix; then exit 1; fi; printf %s "$GOOD"'
    printf '%s\n' "VALUE=don't" > "$test_file"
    expect 'Bash keyword mode loads quietly and preserves apostrophes' "don't" \
        source_run '. "$SCRIPT"; set -k; dotenv_load && printf %s "$VALUE"'
    printf '%s\n' 'VALUE=2+3' > "$test_file"
    reject 'Bash integer checks survive an unset BASH_VERSION' \
        source_run 'unset BASH_VERSION; declare -i VALUE=0; . "$SCRIPT"; dotenv_load --override'
    printf '%s\n' 'VALUE=a[$(printf arithmetic-executed >&2)0]' > "$test_file"
    reject 'Bash integer attributes cannot evaluate assignments' \
        source_run 'declare -i VALUE=0; . "$SCRIPT"; dotenv_load --override'
    case $(cat "$test_dir/stderr") in
        *arithmetic-executed*) printf 'FAIL: integer variable evaluated or leaked its value\n' >&2; exit 1 ;;
    esac
    reject 'Bash array attributes are rejected' \
        source_run 'declare -a VALUE; . "$SCRIPT"; dotenv_load --override'
    printf '%s\n' 'VALUE=$REFERENCE' > "$test_file"
    reject 'Bash typed references are rejected before lookup' \
        source_run 'declare -a REFERENCE; . "$SCRIPT"; dotenv_load'
fi
if "$test_shell" -c '[ -n "${ZSH_VERSION-}" ]'; then
    printf '%s\n' 'GOOD=new' 'HISTSIZE=OTHER=99' > "$test_file"
    expect 'Zsh rejects arithmetic before applying any exports' 'old|unset' \
        source_run 'GOOD=old; . "$SCRIPT"; if dotenv_load --override 2>/dev/null; then exit 1; fi; printf "%s|%s" "$GOOD" "${OTHER-unset}"'
    printf '%s\n' 'VALUE=2+3' > "$test_file"
    reject 'Zsh rejects user-defined integers' \
        source_run 'typeset -i VALUE=0; . "$SCRIPT"; dotenv_load --override'
    printf '%s\n' 'VALUE=$REFERENCE' > "$test_file"
    reject 'Zsh rejects typed references' \
        source_run 'typeset -a REFERENCE; . "$SCRIPT"; dotenv_load'
fi
printf '%s\n' 'VALUE=updated' > "$test_file"
reject 'readonly variables are rejected with a formatted diagnostic' \
    source_run 'readonly VALUE=original; . "$SCRIPT"; dotenv_load --override'
case $(cat "$test_dir/stderr") in
    *"$test_file:1: typed or readonly shell variables are unsupported"*) ;;
    *) printf 'FAIL: missing readonly diagnostic\n' >&2; exit 1 ;;
esac

rm "$test_file"
reject 'missing main file blocks command' run "$test_shell" -c 'printf command-ran'
printf 'VALUE=loaded\n' > "$test_file"
reject 'missing defaults block command' env -i PATH="$PATH" DOTENV_DEFAULT="$test_dir/missing" \
    DOTENV_FILE="$test_file" "$test_shell" "$test_root/dotenv.sh" "$test_shell" -c 'printf command-ran'

cp "$test_file" "$test_dir/file with spaces.env"
expect 'filename containing spaces' loaded env -i PATH="$PATH" DOTENV_FILE="$test_dir/file with spaces.env" \
    "$test_shell" "$test_root/dotenv.sh" "$test_shell" -c 'printf %s "$VALUE"'
expect 'no external tools needed at runtime' loaded env -i PATH=/nonexistent DOTENV_FILE="$test_file" \
    "$test_shell" "$test_root/dotenv.sh" "$test_shell" -c 'printf %s "$VALUE"'
expect 'command arguments are preserved' '<a b><><*><--flag>' run -- "$test_shell" -c \
    'printf "<%s>" "$@"' child 'a b' '' '*' --flag
printf '%s\n' '#!/bin/sh' 'printf "<%s>" "$@"' > "$test_dir/-a"
chmod +x "$test_dir/-a"
expect 'separator protects a command named like an exec option' '<foo></bin/echo><guard>' \
    env -i PATH="$test_dir:$PATH" DOTENV_FILE="$test_file" "$test_shell" "$test_root/dotenv.sh" \
    -- -a foo /bin/echo guard
if run "$test_shell" -c 'exit 37'; then test_status=0; else test_status=$?; fi
expect 'command exit status is preserved' 37 printf '%s' "$test_status"
if run "$test_shell" -c 'kill -TERM "$$"' 2>/dev/null; then test_status=0; else test_status=$?; fi
expect 'command signal status is preserved' 143 printf '%s' "$test_status"
expect 'exec preserves process ID' ok source_run 'before=$$; exec "$SCRIPT" /bin/sh -c '\''[ "$$" = "$1" ] && printf ok'\'' child "$before"'

reject 'unknown option' run --unknown
reject 'unknown option after override' run --override --unknown
reject 'no command' run
reject 'separator without command' run --
expect 'version needs no env file' 'dotenv-shell 1.0.0' \
    env -i DOTENV_FILE=/nonexistent "$test_shell" "$test_root/dotenv.sh" --version
expect 'help needs no env file' 'Usage: dotenv [--override] [--] command [args...]
Load DOTENV_DEFAULT, then DOTENV_FILE (default: .env).
Existing environment values win unless --override is used.
Options: --help, --version, --override, --' \
    env -i DOTENV_FILE=/nonexistent "$test_shell" "$test_root/dotenv.sh" --help

# Test large values (4KB) across unquoted, single-quoted, and double-quoted forms.
test_chunk='0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'
test_chunk=$test_chunk$test_chunk$test_chunk$test_chunk
test_chunk=$test_chunk$test_chunk$test_chunk$test_chunk
test_large=$test_chunk$test_chunk$test_chunk$test_chunk
printf 'BIG_UQ=%s\nBIG_SQ='\''%s'\''\nBIG_DQ="%s"\n' "$test_large" "$test_large" "$test_large" > "$test_file"
expect 'large 4KB values parse cleanly' '4096|4096|4096' \
    run "$test_shell" -c 'printf "%s|%s|%s" "${#BIG_UQ}" "${#BIG_SQ}" "${#BIG_DQ}"'

# Test the installed executable name and default file selection.
printf 'VALUE=loaded\n' > "$test_file"
cp "$test_root/dotenv.sh" "$test_dir/dotenv"
cp "$test_file" "$test_dir/.env"
expect 'installed dotenv finds .env in the working directory' loaded \
    env -i PATH="$PATH" "$test_shell" -c 'cd "$1"; ./dotenv /bin/sh -c '\''printf %s "$VALUE"'\' child "$test_dir"
expect 'empty DOTENV_FILE falls back to .env' loaded \
    env -i PATH="$PATH" DOTENV_FILE='' "$test_shell" -c 'cd "$1"; ./dotenv /bin/sh -c '\''printf %s "$VALUE"'\' child "$test_dir"
printf 'Passed %s checks with %s\n' "$test_count" "$test_shell"
