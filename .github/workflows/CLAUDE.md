# Workflow rules

They hold for every workflow here. A new workflow copies the nearest existing one.

## Names

- Workflow: kebab-case, `<tool>` or `<tool>-<task>`, equal to the file name without `.yml`.
- Job: kebab-case, what it does (`build`, `review`). A matrix job is named after its matrix value.
- Step: always named, kebab-case, `<verb>` or `<verb>-<object>` (`checkout`, `run-claude`).
  The same step has the same name in every workflow.
- `main`'s ruleset requires the checks `build`, `pisadlo`, `brudnopis`, `analyze` and
  `dependency-review` by job name. Rename the job and the ruleset together. `bench` is
  not among them: docs/ARCHITECTURE.md, "Benchmark".
- `claude-code-triage` listens for `ci` by workflow name.

## Hardening

- `permissions: {}` on the workflow; each job grants only what it uses, in alphabetical order.
- Actions are pinned to a full commit SHA with the version in a comment, the same version
  everywhere. Dependabot updates them. An action by a new owner also has to be allowed in
  the repository's Actions settings.
- `actions/checkout` sets `persist-credentials: false`.
- Every job sets `timeout-minutes`.
- Concurrency group: `${{ github.workflow }}-<ref, branch or number>`. It is on the workflow,
  or on the job if the job has an `if`, so that a skipped run cannot cancel a real one.
- No `pull_request_target`. `workflow_run` never checks out the triggering run's code.
- Text from an event (title, body, branch name) reaches a `run` script through `env`,
  never through `${{ }}` in the script.

## Jobs that run Claude

- Only the repository's owner starts them, checked in the job's `if`.
- Steps run only if `HAS_SECRET` is true, so the job passes without a secret.
- `github_token: ${{ github.token }}`, and no `id-token`. Only `claude-code` uses the Claude
  app's token: it has to push commits that start `ci`.
- `claude_args` is a block that starts with `--permission-mode`, `default` or `acceptEdits`.
  The action's default, `auto`, can run tools that `--allowedTools` does not list.
- `show_full_output` stays off: the logs are public.

## Comments

Only what the code cannot show: an external limit, or a reason that is not obvious.
No comment restates the code or a rule in this file.

## Before a commit

    actionlint
    uvx zizmor .github

Both pass. An ignored finding gives its reason on the same line.
