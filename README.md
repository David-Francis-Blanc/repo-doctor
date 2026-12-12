# repo-doctor

One Bash script that looks after all your GitHub repos: it clones and updates them, checks each for missing basics, scans for leaked keys, and builds a portfolio table.

## Use

    ./repodoctor.sh sync      # clone new repos, pull existing ones
    ./repodoctor.sh audit     # README, LICENSE, .gitignore, requirements, big files
    ./repodoctor.sh secrets   # keys and passwords in files and git history (masked output)
    ./repodoctor.sh index     # writes PORTFOLIO.md
    ./repodoctor.sh smoke     # fresh Python venv per repo, installs requirements.txt
    ./repodoctor.sh all       # sync + audit + secrets + index

Settings (environment variables): `REPODOCTOR_OWNER` (GitHub user), `REPODOCTOR_DIR` (where repos go, default `~/repodoctor-repos`), `REPODOCTOR_LIST` (optional file of clone URLs), `REPODOCTOR_MAXKB` (big-file limit).

Without a list file it uses `gh` if you are logged in, otherwise the public GitHub API (public repos only).

## Test

    bash tests/test.sh

The tests build fake repos with a fake AWS example key. No real data is used.

## Limits

The secret scan uses simple patterns, so it can miss things and flag harmless text. If it finds a real key, rotate the key first. Deleting it from history does not make it safe again.
