# CI troubleshooting (Codemagic)

Recurring failure modes and what actually fixes them. Keep this current.

## Symptom → cause → fix

| Log line | Cause | Fix |
|---|---|---|
| `Failed to connect to github.com port 443 after 71 ms: Couldn't connect to server` (in *Fetching app sources*) | The runner cannot open a TCP connection to GitHub. Nothing to do with the repo: it is public, ~500 KB, and clones fine everywhere else. Fast refusal = IP-level block or a broken egress proxy on the runner | Retry later; re-authorise the Codemagic GitHub integration; switch the clone URL to SSH with a deploy key (different path off the runner) |
| `Step 2 script 'Install XcodeGen' exited with status code 7` | `curl` exit 7 = failed to connect, again runner egress | Already mitigated: the step tries an existing binary, then Homebrew, then the pinned release with five retries |
| `** TEST FAILED **` + `error:` lines | Real compile errors | Send the log; the whole list gets fixed in one pass |
| `No available iPhone simulator found` | Runner image without an installed runtime | Use `-destination 'generic/platform=iOS Simulator'` for a build, or pick a concrete device that the image actually lists |

## Facts worth keeping

- The repository is **public** (`w4ylit/prisim27`), so cloning needs no credentials. If Codemagic asks for a token, that is a stale integration, not a repo setting.
- Both workflows install XcodeGen themselves; the project file is generated, never committed. So a clone plus a working Xcode is all a build needs.
- Free plan: 500 macOS minutes/month, one concurrent build, artifacts kept 30 days. Two CI-only failures in a row cost nothing but time — the code is unaffected.

## If Codemagic stays unreachable

1. Retry after 15–30 minutes (these outages have been short both times).
2. Reconnect the GitHub integration in Codemagic → Team settings → Integrations.
3. Point the app at the SSH URL and add a read-only deploy key on GitHub.
4. Fall back to local: `./tools/verify.sh` on any Mac produces the same deduplicated error list, and `./tools/verify.sh --device` builds for a connected iPhone.
5. Last resort, a different macOS CI (Xcode Cloud, Bitrise). GitHub Actions is **not** an option for this project — the user ruled it out.

## What the maintainers need from a failed run

Only two things: the **first failing step's log** (as above) and, if the failure is a compile, the `error:` lines. The full 100 KB log is not needed and does not speed anything up.
