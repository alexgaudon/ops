# Shared by the scheduled deploy scripts. Exit 69 means Git is unreachable.
deploy_fetch() {
  local output
  local connection="Failed to connect to |Could not resolve (host|proxy): |Connection timed out|Operation timed out|Connection reset by peer|Empty reply from server"
  if output=$(LC_ALL=C GIT_TERMINAL_PROMPT=0 git fetch --quiet origin main 2>&1); then
    if [[ -n $output ]]; then printf '%s\n' "$output" >&2; fi
    return 0
  fi
  printf '%s\n' "$output" >&2
  # Git uses the same exit status for connection, authentication and ref errors.
  if grep -Eq "^fatal: unable to access '[^']+': ($connection)" <<< "$output" ||
     grep -Eq '^ssh: (Could not resolve hostname |connect to host [^ ]+ port [0-9]+: (Connection (timed out|refused|reset by peer)|Operation timed out|Network is unreachable|No route to host))' <<< "$output"; then
    return 69
  fi
  return 1
}
