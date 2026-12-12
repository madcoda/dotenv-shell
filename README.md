[![Tests](https://github.com/madcoda/dotenv-shell/actions/workflows/test.yml/badge.svg)](https://github.com/madcoda/dotenv-shell/actions/workflows/test.yml)

# dotenv-shell

Load `.env` files for any command with one portable shell script.

**No runtime dependencies beyond a POSIX shell.** Works with Bash, Dash, Zsh,
and BusyBox ash on macOS and Linux. Useful for scripts, Makefiles, CI jobs, and
small containers.

## Install

From a checkout:

```sh
mkdir -p "$HOME/.local/bin"
cp dotenv.sh "$HOME/.local/bin/dotenv"
chmod +x "$HOME/.local/bin/dotenv"
```

Add `$HOME/.local/bin` to your `PATH`. Keep the executable named `dotenv` or
`dotenv.sh`. You can also copy `dotenv.sh` into a project and run it directly.

For a version-pinned download once `v1.0.0` is published:

```sh
curl -fsSLo dotenv https://github.com/madcoda/dotenv-shell/releases/download/v1.0.0/dotenv
curl -fsSLO https://github.com/madcoda/dotenv-shell/releases/download/v1.0.0/SHA256SUMS
# Linux:
sha256sum -c SHA256SUMS
# macOS alternative: shasum -a 256 -c SHA256SUMS
chmod +x dotenv
```

The checksum tools are only needed to verify downloads, not to run dotenv.

## Run a command

```sh
dotenv my_command arg1 arg2
dotenv -- my_command --some-option
DOTENV_FILE=prod.env dotenv my_command
DOTENV_DEFAULT=defaults.env dotenv my_command
DOTENV_FILE=prod.env DOTENV_DEFAULT=defaults.env dotenv my_command
dotenv --override -- my_command
```

`--help` and `--version` work without a configuration file. Use `--` to end
options. Arguments are passed through unchanged, and dotenv replaces itself
with the command, preserving its exit status and signal behavior.

The file paths are relative to the working directory. An unset or empty
`DOTENV_FILE` defaults to `.env`; a nonempty `DOTENV_DEFAULT` selects an
optional defaults file. Every selected file must exist and be readable. Invalid configuration stops the
command with a diagnostic on stderr containing the filename and line number,
without printing values. Successful loading produces no output.

### Precedence

By default, highest priority first:

1. Variables already set in the environment, including empty values.
2. The main file (`DOTENV_FILE`, or `.env`).
3. The defaults file (`DOTENV_DEFAULT`).

Within a file, the last assignment wins. `--override` lets file assignments
replace existing variables; the main file still overrides defaults.

Files are read in order, defaults first. Interpolation uses the values available
at that point; it does not resolve forward references or recompute earlier
values. Existing values protected by the default precedence are also used for
interpolation.

### Makefiles

```make
build:
	dotenv ./build.sh
```

To load the environment once for all recipes, run `dotenv make`.

## Load into the current shell

```sh
. /path/to/dotenv.sh
dotenv_load
# Or replace existing values:
dotenv_load --override
```

Sourcing defines the loader; it does not load files. `dotenv_load` uses the same
`DOTENV_FILE` and `DOTENV_DEFAULT` settings as the command. Existing shell
variables, including unexported ones, are preserved and exported when their keys
appear in a file. A parse failure returns nonzero before applying any variables.
The loader preserves positional arguments, shell options, and unrelated variables.

POSIX shells have no standard way to detect sourcing. Zsh and Bash detect
sourcing automatically; in other shells, the script recognizes the executable
names `dotenv` and `dotenv.sh`. If your **calling script** has either name in a
plain POSIX shell, explicitly select source-only mode:

```sh
DOTENV_SOURCE_ONLY=1 . /path/to/dotenv.sh
dotenv_load
```

Do not export `DOTENV_SOURCE_ONLY` when running dotenv as a command. Functions
and variable names starting with `dotenv__` are reserved for internal use.
Use ordinary scalar variables. Bash and Zsh reject integer, array, and readonly
variables during loading, including references to them. The loader also rejects
Bash namerefs and Zsh floating-point parameters because these types can change
how values are read or assigned. Shell-special names (`BASH*`, `EUID`, `UID`, `PPID`, `SHELLOPTS`,
`POSIXLY_CORRECT`, `RANDOM`, `SRANDOM`, `SECONDS`, `LINENO`, `HISTCMD`, `OPTIND`, `OPTARG`, `IFS`,
`PS0`–`PS4`, `PROMPT_COMMAND`, and `GLOBIGNORE`) are also rejected, including
references to them. These checks prevent shell features from evaluating values
or changing execution options during loading.

## File syntax

```dotenv
# Blank lines and comments are allowed.
HOST=localhost
PORT = 8080
EMPTY=
export OPTIONAL_PREFIX=yes
URL="http://${HOST}:$PORT"
LITERAL='$HOST stays literal'
PASSWORD=don't-interpret|this
LABEL=hello world # trailing comment
HASH=hello#world
QUOTED="a # is literal inside quotes"
ESCAPED="a quote: \"; a backslash: \\; a dollar: \$"
```

- One assignment per line. Names match `[A-Za-z_][A-Za-z0-9_]*`.
- Leading/trailing spaces and tabs around names and unquoted values are ignored.
- An unquoted `#` begins a comment at the start of a value or after a space/tab.
- A value starting with a single or double quote must have a matching closing
  quote, followed only by whitespace or a comment.
- Single-quoted values are literal. Unquoted and double-quoted values expand only
  `$NAME` and `${NAME}`. Unset references become empty strings.
- Double quotes support `\"`, `\\`, and `\$`; other backslashes remain literal.
  Backslashes in unquoted and single-quoted values remain literal.
- Command substitutions such as `$(command)` and backticks are treated as text,
  never executed. Shell expressions such as `${NAME:-default}` are rejected.
- CRLF and a missing final newline are supported. Multiline values are not.

The format is deliberately small; it is not a shell script or a claim of exact
compatibility with every dotenv implementation. Internal `eval` calls only read
validated variable names or apply safely quoted, generated assignments. File
contents are never evaluated as shell code.

## Migration from the original script

- Existing values now win, including empty values. Use `--override` to retain the
  old file-overwrites-environment behavior.
- Replace `. dotenv` with `. /path/to/dotenv.sh` followed by `dotenv_load`.
  Sourcing no longer enables `set -e` or runs the caller's arguments (subject to
  the executable-name caveat above).
- Single quotes now prevent interpolation. Shell commands and advanced expansion
  operators in values are no longer evaluated.
- Missing selected files and malformed input now fail before the command runs.
  Missing-file messages go to stderr, rather than stdout.
- Running dotenv without a command reports a usage error. Use `dotenv_load` to
  update the current shell.
- `VERBOSE=1` debug logging has been removed; successful runs produce no output.

## Development

```sh
sh tests/dotenv-test.sh
TEST_SHELL=/bin/bash sh tests/dotenv-test.sh
TEST_SHELL=/bin/dash sh tests/dotenv-test.sh
TEST_SHELL=/bin/ash sh tests/dotenv-test.sh # BusyBox
shellcheck dotenv.sh tests/dotenv-test.sh
```

Tests use standard development utilities; the installed script uses only shell
built-ins. CI runs the same suite on macOS/Linux and checks it with ShellCheck.

## Releasing

After merging and checking CI, create a tag matching `dotenv --version`:

```sh
git tag v1.0.0
git push origin v1.0.0
```

The release workflow tests the tagged script, packages it as `dotenv`, generates
`SHA256SUMS`, and publishes those files in a GitHub release. No build step or
package registry is required.

## License

MIT. See [LICENSE](LICENSE).
