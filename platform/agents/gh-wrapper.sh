#!/bin/sh
# gh with the short-lived GitHub App token from Secret github-token (D37). git uses it too,
# through its credential helper `gh auth git-credential`.
token=/run/github/token
if [ -r "$token" ]; then
  GH_TOKEN=$(cat "$token")
  export GH_TOKEN
fi
exec /usr/local/bin/gh "$@"
