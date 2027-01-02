# The redaction and the leak guard every output nixlab hands on goes
# through: nixlab doctor --report's support bundle (doctor-report.sh) and
# every nixlab mcp result (mcp.sh). Read into both by their Nix files
# (tools/ops/doctor.nix, tools/ops/mcp.nix), with @LEAK_GUARD@ substituted:
# one copy of these patterns, never a second.

leak_lines() {
  # <file>: the line numbers in it that look like a secret in plain text
  # (never their content), one per line as "N: why it was flagged".
  bash "@LEAK_GUARD@" --lines "$1"
}

# Credential-shaped values nixlab doesn't control -- an app's own logs, not
# nixlab's: a connection URL, a password=/token=/... field or its JSON
# form, an Authorization or X-Api-Key header, a cloud provider's or a
# forge's own token, a JSON Web Token (an Authorization header with any
# of the usual schemes, Forgejo's and Gitea's `token` too, in a log line
# or its JSON form). One list, both here and in
# credential_lines below (the refusal gate's own check for the same
# shapes, in case one of them survives): never a sops ENC[...] value
# (ciphertext, safe to show, redact_vars already leaves it alone; here,
# for the same reason, across every section, not just vars.nix). The
# password/token/key value stops before a `;` too, not just quotes,
# space and `,}` -- otherwise it swallows redact_vars's own trailing
# `;` on a key name that already contains one of these words (e.g.
# `myApiToken = <redacted>;` loses its `;`, since "Token" matches on
# its own).
redact_credentials() {
  sed -E '
    /ENC\[/! {
      s#([a-zA-Z][a-zA-Z0-9+.-]*://[^/@[:space:]:]+:)[^@[:space:]]+(@)#\1<redacted>\2#g
      s/(password|passwd|secret|token|api[_-]?key)([[:space:]]*[=:][[:space:]]*"?)[^"[:space:],};]+/\1\2<redacted>/gI
      s/(Authorization"?:[[:space:]]*"?(Bearer|Basic|Digest|Negotiate|token)[[:space:]]+)[^[:space:]"]+/\1<redacted>/gI
      s/(X-Api-Key:[[:space:]]*)[^[:space:]]+/\1<redacted>/gI
      s/AKIA[0-9A-Z]{16}/<redacted>/g
      s/gh[ps]_[A-Za-z0-9]{36,}/<redacted>/g
      s/github_pat_[A-Za-z0-9_]{20,}/<redacted>/g
      s/eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/<redacted>/g
    }
  ' "$1"
}

# credential_lines <file>: the same shapes, by line number (never their
# content) -- what redact_credentials should have caught but didn't.
# Never its own <redacted> placeholder (stripped first) and never an ENC[
# value (left alone on purpose, not a leak): the values only, so a
# credential on the same line as one (which redact_credentials leaves
# alone, the whole line) is still flagged, and the result refused.
credential_lines() {
  local stripped
  stripped=$(mktemp)
  sed -E 's/ENC\[[^]]*\]//g; s/<redacted>//g' "$1" >"$stripped"
  grep -nE -- '[a-zA-Z][a-zA-Z0-9+.-]*://[^/@[:space:]:]+:[^@[:space:]]+@' "$stripped" |
    sed 's/:.*/: a URL with a password in it/' || true
  grep -niE -- '(password|passwd|secret|token|api[_-]?key)[[:space:]]*[=:][[:space:]]*"?[^"[:space:],};]+' "$stripped" |
    sed 's/:.*/: a password, token or key in plain text/' || true
  grep -niE -- 'Authorization"?:[[:space:]]*"?(Bearer|Basic|Digest|Negotiate|token)[[:space:]]+[^[:space:]"]+' "$stripped" |
    sed 's/:.*/: an Authorization header/' || true
  grep -niE -- 'X-Api-Key:[[:space:]]*[^[:space:]]+' "$stripped" |
    sed 's/:.*/: an X-Api-Key header/' || true
  grep -nE -- 'AKIA[0-9A-Z]{16}' "$stripped" |
    sed 's/:.*/: an AWS access key/' || true
  grep -nE -- 'gh[ps]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{20,}' "$stripped" |
    sed 's/:.*/: a GitHub token/' || true
  grep -nE -- 'eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+' "$stripped" |
    sed 's/:.*/: a JSON Web Token/' || true
  rm -f "$stripped"
  return 0
}
