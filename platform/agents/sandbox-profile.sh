# Sourced by login shells (bash -l, sh -l) after /etc/profile, which overwrites PATH with Debian's
# default list. Agents (Claude Code, Codex) run commands in login shells, so restore the pod's PATH:
# without /opt/github/bin first, `gh` is the bare binary and git has no GitHub credentials (D38).
if [ -n "$SANDBOX_PATH" ]; then
  PATH="$SANDBOX_PATH"
  export PATH
fi
