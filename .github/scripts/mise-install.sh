#!/usr/bin/env bash
# Installs, with mise, the tools named and each tool they depend on: the
# depends of a tool's entry in mise.toml, recursively, that mise lists
# among the tools of this system. With no tool named, mise installs
# every tool of this system, and orders the depends itself. Each
# workflow lists only the tools its job uses, and only mise.toml lists
# what each depends on: mise installs only the tools on its command line, and
# refuses one whose depends are not installed (src/install_context.rs).
#
# A tool whose name holds a dot gets no depends here: mise config get
# reads the dots as the path to the key.
#
# ruby names the Ruby that mise.toml gives this system, whichever tool
# holds it: http:outfit-ruby, or in the mise.toml of an older tag, which
# installed.yml and package-managers.yml check out, http:rubyinstaller-head
# on Windows and mise's core ruby elsewhere. A workflow names it the same
# way for every commit, tag, and system.
set -euo pipefail

# Prints the depends of TOOL's entry in mise.toml, one a line, and
# nothing for an entry without them. mise prints a list as ["a", "b"],
# and a single tool bare.
depends_of() {
  local errors status=0 out
  errors=$(mktemp)
  out=$(mise config get --file mise.toml "tools.$1.depends" 2>"$errors") || status=$?
  if [ "$status" -ne 0 ]; then
    if grep -q "Key not found" "$errors"; then
      rm -f "$errors"
      return 0
    fi
    cat "$errors" >&2
    rm -f "$errors"
    return "$status"
  fi
  rm -f "$errors"
  printf '%s\n' "$out" | tr -d '[]",\r' | tr ' ' '\n' | sed '/^$/d'
}

# The tools of this system, one a line, as mise lists them, asked for
# only once some tool needs them, since mise resolves every tool's
# version to list them.
configured=""
listed=false

# Whether TOOL is one of this system's tools.
here() {
  if [ "$listed" = false ]; then
    configured=$(mise ls --current --no-header | awk '{ print $1 }')
    listed=true
  fi
  # No pipe here: a reader that stops at its first match, such as grep
  # -q, can end before the writer of the list has, and under pipefail the
  # writer's failure reads as no match.
  [[ $'\n'$configured$'\n' == *$'\n'"$1"$'\n'* ]]
}

queue=()
for tool in "$@"; do
  if [ "$tool" = ruby ]; then
    for candidate in http:outfit-ruby http:rubyinstaller-head ruby; do
      if here "$candidate"; then
        tool=$candidate
        break
      fi
    done
    here "$tool" || { echo "mise-install.sh: mise.toml gives this system no Ruby" >&2; exit 1; }
  fi
  queue+=("$tool")
done

tools=()
while [ "${#queue[@]}" -gt 0 ]; do
  tool=${queue[0]}
  queue=("${queue[@]:1}")
  case " ${tools[*]-} " in *" $tool "*) continue ;; esac
  tools+=("$tool")
  depends=$(depends_of "$tool")
  [ -n "$depends" ] || continue
  for dependency in $depends; do
    if here "$dependency"; then
      queue+=("$dependency")
    fi
  done
done

echo "mise install ${tools[*]-}" >&2
exec mise install ${tools[@]+"${tools[@]}"}
