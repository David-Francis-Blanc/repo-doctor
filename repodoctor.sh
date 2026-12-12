#!/usr/bin/env bash
# repodoctor - clone, audit, secret-scan and index all your GitHub repos.
set -uo pipefail

OWNER="${REPODOCTOR_OWNER:-David-Francis-Blanc}"
WORKDIR="${REPODOCTOR_DIR:-$HOME/repodoctor-repos}"
LISTFILE="${REPODOCTOR_LIST:-./repos.txt}"   # optional: one clone URL or path per line
MAXKB="${REPODOCTOR_MAXKB:-5120}"

PATTERNS='AKIA[0-9A-Z]{16}|ghp_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{40,}|sk-[A-Za-z0-9]{20,}|xox[baprs]-[A-Za-z0-9-]{10,}|-----BEGIN (RSA |EC |OPENSSH |DSA )?PRIVATE KEY-----|(api[_-]?key|secret|passwd|password|token)[A-Za-z_]*[[:space:]]*[=:][[:space:]]*["'"'"'][^"'"'"' ]{8,}["'"'"']'

usage() {
  cat <<U
Usage: repodoctor.sh <command>
  sync     clone new repos and pull existing ones into \$WORKDIR
  audit    check each repo for README, LICENSE, .gitignore, requirements, big files
  secrets  scan files and full git history for keys and passwords (output is masked)
  index    write PORTFOLIO.md, a table of all your repos
  smoke    build a fresh Python venv per repo and install its requirements
  all      sync, audit, secrets, index
Settings (env vars): REPODOCTOR_OWNER, REPODOCTOR_DIR, REPODOCTOR_LIST, REPODOCTOR_MAXKB
U
}

list_repos() {
  if [[ -f "$LISTFILE" ]]; then
    grep -v '^[[:space:]]*\(#\|$\)' "$LISTFILE"
  elif command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    gh repo list "$OWNER" --limit 200 --json url -q '.[].url'
  else
    curl -fsS "https://api.github.com/users/$OWNER/repos?per_page=100" \
      | grep -o '"clone_url": *"[^"]*"' | cut -d'"' -f4
  fi
}

repo_dirs() {
  [[ -d "$WORKDIR" ]] || { echo "No $WORKDIR yet. Run: $0 sync" >&2; return 1; }
  local d
  for d in "$WORKDIR"/*/; do [[ -d "$d/.git" ]] && echo "${d%/}"; done
}

cmd_sync() {
  mkdir -p "$WORKDIR"
  local urls n=0 fail=0 url name
  urls=$(list_repos) || { echo "Could not get repo list." >&2; return 1; }
  [[ -z "$urls" ]] && { echo "Repo list is empty." >&2; return 1; }
  while IFS= read -r url; do
    name=$(basename "${url%.git}")
    if [[ -d "$WORKDIR/$name/.git" ]]; then
      if git -C "$WORKDIR/$name" pull --ff-only -q 2>/dev/null; then echo "updated  $name"; else echo "FAILED   $name (pull)"; ((fail++)); fi
    else
      if git clone -q "$url" "$WORKDIR/$name" 2>/dev/null; then echo "cloned   $name"; else echo "FAILED   $name (clone; private or missing?)"; ((fail++)); fi
    fi
    ((n++))
  done <<< "$urls"
  echo "-- $n repos, $fail failed"
}

cmd_audit() {
  local d name issues total=0 bad=0 f big
  printf '%-32s %s\n' REPO PROBLEMS
  while IFS= read -r d; do
    name=$(basename "$d"); issues=()
    ls "$d" | grep -qi '^readme' || issues+=("no README")
    ls "$d" | grep -qi '^licen[sc]e' || issues+=("no LICENSE")
    [[ -f "$d/.gitignore" ]] || issues+=("no .gitignore")
    if git -C "$d" ls-files | grep -q '\.py$'; then
      ls "$d" | grep -qiE '^(requirements.*\.txt|pyproject\.toml|environment\.yml|setup\.py)$' || issues+=("python but no requirements")
    fi
    while IFS= read -r f; do
      [[ -f "$d/$f" ]] || continue
      big=$(( $(wc -c < "$d/$f") / 1024 ))
      (( big > MAXKB )) && issues+=("big file: $f (${big}KB)")
    done < <(git -C "$d" ls-files)
    git -C "$d" ls-files | grep -qE '(^|/)(\.env|.*\.pem|id_rsa)$' && issues+=("tracked .env/key file")
    ((total++))
    if ((${#issues[@]})); then ((bad++)); printf '%-32s %s\n' "$name" "$(IFS=';'; echo "${issues[*]}")"
    else printf '%-32s ok\n' "$name"; fi
  done < <(repo_dirs)
  echo "-- $total repos, $bad with problems"
}

mask() { local s="$1"; echo "${s:0:6}…(${#s} chars)"; }

cmd_secrets() {
  local d name hits total=0 m
  while IFS= read -r d; do
    name=$(basename "$d"); hits=0
    while IFS= read -r m; do
      [[ -z "$m" ]] && continue
      echo "FILE     $name: $(mask "$m")"; ((hits++))
    done < <(git -C "$d" grep -IohE "$PATTERNS" 2>/dev/null | sort -u)
    while IFS= read -r m; do
      [[ -z "$m" ]] && continue
      echo "HISTORY  $name: $(mask "$m")"; ((hits++))
    done < <(git -C "$d" log --all -p --no-color 2>/dev/null | grep -E '^[+]' | grep -ohE "$PATTERNS" | sort -u | head -20)
    ((hits)) && ((total+=hits))
  done < <(repo_dirs)
  echo "-- $total possible secrets (masked). If real: rotate the key first, then clean history."
  return 0
}

cmd_index() {
  local out="$WORKDIR/PORTFOLIO.md" d name desc py last
  { echo "# Portfolio"; echo; echo "| Repo | What it is | Python files | Last commit |"; echo "|---|---|---|---|"; } > "$out"
  while IFS= read -r d; do
    name=$(basename "$d")
    desc=$(ls "$d" | grep -i '^readme' | head -1 | while read -r r; do grep -vE '^\s*(#|$|\[|!|<)' "$d/$r" | head -1; done)
    desc=${desc//|/-}; desc=${desc:0:90}
    py=$(git -C "$d" ls-files | grep -c '\.py$')
    last=$(git -C "$d" log -1 --format=%cs 2>/dev/null)
    echo "| $name | ${desc:-(no description)} | $py | ${last:-n/a} |" >> "$out"
  done < <(repo_dirs)
  echo "Wrote $out"
}

cmd_smoke() {
  local d name tmp pass=0 fail=0 skip=0
  while IFS= read -r d; do
    name=$(basename "$d")
    if [[ ! -f "$d/requirements.txt" ]]; then echo "skip     $name (no requirements.txt)"; ((skip++)); continue; fi
    tmp=$(mktemp -d)
    if python3 -m venv "$tmp/v" && timeout 300 "$tmp/v/bin/pip" install -q -r "$d/requirements.txt" >"$tmp/log" 2>&1; then
      echo "pass     $name"; ((pass++))
    else
      echo "FAIL     $name: $(tail -1 "$tmp/log")"; ((fail++))
    fi
    rm -rf "$tmp"
  done < <(repo_dirs)
  echo "-- pass $pass, fail $fail, skipped $skip"
}

case "${1:-}" in
  sync) cmd_sync ;;
  audit) cmd_audit ;;
  secrets) cmd_secrets ;;
  index) cmd_index ;;
  smoke) cmd_smoke ;;
  all) cmd_sync; echo; cmd_audit; echo; cmd_secrets; echo; cmd_index ;;
  *) usage; exit 1 ;;
esac
