# Finds the claude command (contract section 2). Sourced by refresh.sh, learn.sh, revise-skill.sh
# and install.sh, so all four look in the same places.
#
# claude_path PINNED [PATHLIST]: prints the claude to use and returns 0, or returns 1.
#   1. PINNED (config CLAUDE_BIN) when it is an executable file.
#   2. The first claude on PATHLIST (absolute folders only; default $PATH).
#   3. ~/.local/bin/claude, /opt/homebrew/bin/claude, /usr/local/bin/claude.
#   4. The newest copy kept by the native installer (~/.local/share/claude/versions/<version>),
#      then the newest copy inside the Claude desktop app's folder. Claude Code updates itself and
#      deletes old versions, which can leave the link in 3 (and a pinned path) pointing at nothing.
claude_path() {
  local pinned=$1 pathlist=${2-$PATH} d c
  local -a found
  if [[ $pinned == /* && -f $pinned && -x $pinned ]]; then print -r -- $pinned; return 0; fi
  for d in ${(s.:.)pathlist}; do
    if [[ $d == /* && -f $d/claude && -x $d/claude ]]; then print -r -- $d/claude; return 0; fi
  done
  for c in $HOME/.local/bin/claude /opt/homebrew/bin/claude /usr/local/bin/claude; do
    if [[ -f $c && -x $c ]]; then print -r -- $c; return 0; fi
  done
  found=($HOME/.local/share/claude/versions/*(N-.*nOn)
         "$HOME/Library/Application Support/Claude/claude-code"/*/*/claude.app/Contents/MacOS/claude(N-.*nOn))
  for c in $found; do
    if [[ -f $c && -x $c ]]; then print -r -- $c; return 0; fi
  done
  return 1
}
