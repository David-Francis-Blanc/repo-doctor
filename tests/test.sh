#!/usr/bin/env bash
# Builds two fake repos, runs every command, checks the results.
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export REPODOCTOR_DIR="$T/work" REPODOCTOR_LIST="$T/repos.txt"
mk() { git init -q "$T/src/$1"; git -C "$T/src/$1" config user.email t@t.t; git -C "$T/src/$1" config user.name t; }
mkdir -p "$T/src"; mk good; mk bad
printf '# Good\nA tidy project.\n' > "$T/src/good/README.md"; echo MIT > "$T/src/good/LICENSE"; echo '*.pyc' > "$T/src/good/.gitignore"
echo 'print(1)' > "$T/src/good/a.py"; echo 'requests' > "$T/src/good/requirements.txt"
echo "key = AKIA""IOSFODNN7EXAMPLE" > "$T/src/bad/config.py"
for r in good bad; do git -C "$T/src/$r" add -A; git -C "$T/src/$r" commit -qm init; done
printf '%s\n' "$T/src/good" "$T/src/bad" > "$T/repos.txt"
pass=0; fail=0
check() { if grep -q "$2" <<<"$3"; then echo "PASS $1"; ((pass++)); else echo "FAIL $1"; ((fail++)); fi; }
check sync     "cloned   good"           "$("$HERE/repodoctor.sh" sync)"
A=$("$HERE/repodoctor.sh" audit)
check audit-ok "good *ok"                "$A"
check audit-bad "bad .*no README"        "$A"
S=$("$HERE/repodoctor.sh" secrets)
check secrets  "AKIAIO…"                 "$S"
check masked   "20 chars"                "$S"
"$HERE/repodoctor.sh" index >/dev/null
check index    "| good | A tidy project" "$(cat "$T/work/PORTFOLIO.md")"
check resync   "updated  good"           "$("$HERE/repodoctor.sh" sync)"
echo "$pass passed, $fail failed"; [[ $fail -eq 0 ]]
