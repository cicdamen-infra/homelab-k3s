#!/bin/sh
# gh with the short-lived GitHub App tokens from Secret github-token (D37, D39), and git's credential helper.
#   /run/github/token        CICDamen, all repositories
#   /run/github/token-infra  cicdamen-infra, repos selected on the App installation (D41): branches and PRs, merging needs approval
# The infra token is used when the command names cicdamen-infra (an argument or GH_REPO), or when the current
# repo's origin is in that org; everything else uses the main token.
#
# T3 Code asks gh for tokens per account (D50): it runs `gh auth token --user <account>` from its own directory, not
# the repo, and picks the account from owner rules in its settings. So the two tokens are also offered as two gh
# accounts, and the t3 start command in sandbox.yaml seeds the rule "owner cicdamen-infra -> cicdamen-agent-infra".
# Keep the account names in step with that rule.
dir=/run/github
org=cicdamen-infra
personal_account=cicdamen-agent
infra_account=cicdamen-agent-infra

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

# The accounts, as `gh auth status --json hosts` reports them (what T3 lists in Settings > Source control).
# tokenSource must not be GH_TOKEN: T3 would treat that as a server-wide override and ignore its account rules.
if [ "$1 $2" = "auth status" ]; then
  case " $* " in
    *" --json "* | *" --json="*)
      sep=
      account() { # $1: login, $2: token file, $3: active
        [ -r "$2" ] || return 0
        printf '%s{"state":"success","active":%s,"host":"github.com","login":"%s","tokenSource":"%s","gitProtocol":"https"}' \
          "$sep" "$3" "$1" "$2"
        sep=,
      }
      printf '{"hosts":{"github.com":['
      account "$personal_account" "$dir/token" true
      account "$infra_account" "$dir/token-infra" false
      printf ']}}\n'
      exit 0
      ;;
  esac
fi

# The active account, which T3 uses for repos without a rule.
if [ "$1 $2 $3" = "config get user" ]; then
  echo "$personal_account"
  exit 0
fi

# A token for a named account. Without --user, the usual choice below (argument, GH_REPO, origin) applies.
if [ "$1 $2" = "auth token" ]; then
  user= host=github.com prev=
  for arg in "$@"; do
    case "$prev" in
      -u | --user) user=$arg ;;
      -h | --hostname) host=$arg ;;
    esac
    case "$arg" in
      --user=*) user=${arg#--user=} ;;
      --hostname=*) host=${arg#--hostname=} ;;
    esac
    prev=$arg
  done
  file=
  case "$host:$user" in
    "github.com:") ;;
    "github.com:$personal_account") file=$dir/token ;;
    "github.com:$infra_account") file=$dir/token-infra ;;
    *)
      echo "no oauth token found for $host${user:+ account $user}" >&2
      exit 1
      ;;
  esac
  if [ -n "$file" ]; then
    if [ -r "$file" ]; then
      printf '%s\n' "$(cat "$file")"
      exit 0
    fi
    echo "no oauth token found for $host account $user (no $file yet)" >&2
    exit 1
  fi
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
