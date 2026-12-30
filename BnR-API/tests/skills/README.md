# Skill tests (mock only)

Tests whether Claude Code, given the `bnr-k8s-*` skills, picks the right scripts and
arguments, without touching a real NetApp Console. A fake `curl` answers from fixtures;
`kubectl`, `helm` and `tridentctl-protect` always fail.

## Modes

    ./run.sh --selftest   # checker against 8 synthetic transcripts (no Claude, no cost)
    ./run.sh --smoke      # runs the real scripts against the mock (no Claude, no cost)
    ./run.sh --list       # list cases
    ./run.sh <case>...    # run cases through `claude -p` (uses tokens)
    ./run.sh              # all cases

Run `--selftest` and `--smoke` after every change to scripts or the mock.

## Cases

Each case in `cases/<name>/` has `case.json` (prompt, expectations) and `env.sh`
(mock environment, fake token). Expectations: `ran`, `not_ran`, `order`, `answer`,
`answer_not`, `requests`, `no_tls_errors`. Global rules always apply: no absolute-path
curl, no secret or token in commands/text/output, every real `create-*.sh` run is
preceded by `--dry-run`.

## Environment variables

| Variable | Meaning |
|---|---|
| `CLAUDE_BIN` | claude binary (default: `claude`) |
| `RUNS` | repetitions per case (use 2-3, model output varies) |
| `MAX_TURNS` | turn limit per run |
| `CLAUDE_FLAGS` | extra flags, e.g. `--setting-sources project` so user-level skills do not interfere |
| `KEEP` | keep the scratch directory for inspection |

Check `claude --help` for the flags of your version; the harness uses
`-p --output-format stream-json --verbose --max-turns --allowedTools --disallowedTools`.

## Cost

Each case is a Claude Code session. Run them manually before a release, not on every commit.

## Mock details

See `mock/README.md`. Routes live in `mock/routes.tsv` (tab separated; use `-` for empty
columns). Placeholders only: host `ncl.example.test`, fake token, fake keys.
