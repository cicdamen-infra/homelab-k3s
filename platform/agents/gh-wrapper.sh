#!/bin/sh
# gh with the short-lived GitHub App tokens from Secret github-token (D37, D39), and git's credential helper.
#   /run/github/token        CICDamen, all repositories
#   /run/github/token-infra  cicdamen-infra, repos selected on the App installation (D41): branches and PRs, merging needs approval
# The infra token is used when the command names cicdamen-infra (an argument or GH_REPO), or when the current
# repo's origin is in that org; everything else uses the main token.
dir=/run/github
org=cicdamen-infra

token_file() { # $1: "infra" or ""
  if [ "$1" = infra ] && [ -r "$dir/token-infra" ]; then
    echo "$dir/token-infra"
  else
    echo "$dir/token"
  fi
}

# git credential helper (credential.useHttpPath=true, so git sends path=<owner>/<repo>.git)
if [ "$1 $2" = "auth git-credential" ]; then
  [ "$3" = get ] || exit 0 # store/erase: nothing to keep
  scope=
  while IFS= read -r line && [ -n "$line" ]; do
    case "$line" in
      "path=$org/"*) scope=infra ;;
    esac
  done
  file=$(token_file "$scope")
  [ -r "$file" ] || exit 0 # no token yet: git falls through to its own prompt and fails
  printf 'username=x-access-token\npassword=%s\n' "$(cat "$file")"
  exit 0
fi

scope=
case "$GH_REPO" in "$org/"*) scope=infra ;; esac
for arg in "$@"; do
  case "$arg" in *"$org"*) scope=infra ;; esac
done
if [ -z "$scope" ]; then
  case "$(git config --get remote.origin.url 2>/dev/null)" in
    *"github.com/$org/"* | *"github.com:$org/"*) scope=infra ;;
  esac
fi

file=$(token_file "$scope")
if [ -r "$file" ]; then
  GH_TOKEN=$(cat "$file")
  export GH_TOKEN
fi
exec /usr/local/bin/gh "$@"
