#!/bin/zsh
# Double-click to install (or update) Briefing Dashboard. It asks nothing; it takes a few minutes.
# The real script is in the "Files (don't open)" folder next to this file.
cd -- "${0:A:h}/Files (don't open)" || { print "The folder \"Files (don't open)\" is missing next to this file. Unzip the package again."; exit 1; }
/bin/zsh ./install.sh "$@"
print
print "You can close this window now."
