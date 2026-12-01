# 🧹 Local Branch Cleanup

An interactive Bash script for reviewing and deleting accumulated **local Git branches**.

Select branches by number, review color-coded groups, and confirm each group before deletion.

> **Local deletion only.** The script queries GitHub for information.
> Its deletion commands affect local branches; they do not delete remote branches
> or modify pull requests.

---

## ✨ Features

- Numbered branch selection in a simple terminal interface.
- Red, green and purple groups with separate confirmations.
- Pull request status and author information.
- Relative commit ages, such as `3h ago` and `4d ago`.
- Local branches without remote tracking.
- Local copies of branches from unavailable repositories.
- Preview mode, including simulated `FORCE` confirmation.
- Checks for changed commits and branches used in worktrees.
- PR lookup results reused during each execution.

## 🚀 Quick start

1. Place [clean-local-branches.sh](./clean-local-branches.sh) inside the repository whose local branches you want to clean.
2. Authenticate GitHub CLI for the GitHub hosts used by that repository.
3. Start with preview mode:

```bash
bash clean-local-branches.sh --preview
```

After reviewing the simulation, run the interactive cleanup:

```bash
bash clean-local-branches.sh
```

> **The script location determines the target repository.**
> Copy it into each repository you want to clean.
> Check the `Repository:` line displayed at startup.

## 📋 Requirements

| Requirement | Purpose |
|---|---|
| Bash 4 or newer | Runs the script and its arrays. |
| Git | Reads branch information and performs local deletion. |
| GitHub CLI (`gh`) | Queries GitHub or GitHub Enterprise. |
| `date` and `dirname` | Standard command-line utilities used by the script. |
| Interactive terminal | Required for selection and confirmation. |

GitHub authentication is needed to verify PR status and authors.
Branches belonging to unavailable remotes can still be listed and selected.

## ⌨️ Commands

| Command | Behavior |
|---|---|
| `bash clean-local-branches.sh --help` | Show help and exit. |
| `bash clean-local-branches.sh -h` | Show help and exit. |
| `bash clean-local-branches.sh --preview` | Simulate the cleanup flow without deleting branches. |
| `bash clean-local-branches.sh` | Start interactive local cleanup. |

Help performs no Git or GitHub operations.

## 🎨 Color groups

Branches appear in this order:

| Order | Color | Group |
|---|---|---|
| 1 | 🔴 Red | Your merged PRs whose local tip differs from the PR head commit. |
| 2 | 🟢 Green | Your merged PRs whose local tip matches the PR head commit. |
| 3 | 🟣 Purple | Local branches with another or unknown PR author. |

Purple branches can have any listed status, including `MERGED`.

The comparison uses your authenticated GitHub account for the relevant host.
The last commit author is displayed separately and does not determine the group.

Colors are disabled with `TERM=dumb` or a nonempty `NO_COLOR` value:

```bash
NO_COLOR=1 bash clean-local-branches.sh --preview
```

## 🏷️ Branch statuses

| Status | Meaning |
|---|---|
| `MERGED` | The local tip matches the head commit of a merged PR. |
| `TIP DIFFERS` | The PR was merged, but the local tip differs from its head commit. |
| `OPEN PR` | An open PR by another author. |
| `NOT MERGED` | A PR by another author, closed without merging. |
| `NO TRACKING` | No remote tracking, or tracking another local branch. |
| `NO PR FOUND` | No PR matched the lookup in the tracking repository. |
| `PR UNAVAILABLE` | The PR lookup failed. |
| `REMOTE UNAVAILABLE` | Required remote metadata could not be obtained. |

`TIP DIFFERS` can mean ahead, behind or diverged. It does not automatically
mean unpublished changes.

`NO TRACKING` does not prove that a branch was never published.

## 🔎 What each branch shows

Illustrative terminal output:

```text
----------------------------------------
  1. SELECT LOCAL BRANCHES
----------------------------------------

Available branches: 3

  [ 1] (TIP DIFFERS) feat/navigation
       origin: MERGED #18; local tip differs from merged PR
       Last commit: 4d ago
       PR author: your-user
       Commit author: Your Name

  [ 2] (MERGED) fix/notification
       origin: MERGED #21; remote branch deleted
       Last commit: 3h ago
       PR author: your-user
       Commit author: Your Name

  [ 3] (REMOTE UNAVAILABLE) feat/old-experiment
       archive: repository or API unavailable; merge not verified
       Last commit: 25d ago
       PR author: Unknown
       Commit author: Another Developer

Choose numbers separated by spaces (e.g. 1 3 7).
Press Enter to cancel.
> 1 3
```

`Last commit` describes the age of the branch's tip commit.
It does not indicate when you downloaded or last checked out the branch.

## 🔄 Cleanup workflow

```text
Inspect branches
       ↓
Select branch numbers
       ↓
Confirm each selected color group
       ↓
Check branch commit and worktree usage
       ↓
Attempt normal deletion
       ↓
Optional FORCE confirmation for remaining branches
       ↓
Display the result
```

### 1. Select

Enter numbers separated by spaces:

```text
> 1 3 5
```

Repeated numbers are counted once. Invalid numbers stop the script before deletion.
Press Enter without a selection to cancel.

### 2. Confirm groups

Each selected group receives its own question and separator:

```text
----------------------------------------
Do you want to delete these merged LOCAL branches?

  2. (MERGED) fix/notification

YES / NO
> YES
```

Red and purple groups also display a warning about potentially losing local work.

Answers are case-insensitive. Empty or invalid answers repeat the question.
Answering `NO` keeps every branch in that group.

### 3. Delete locally

Before attempting deletion, the script checks that the branch:

- Still points to the commit shown during selection.
- Is not used in a worktree.

Normal deletion uses:

```bash
git branch --delete -- BRANCH_NAME
```

If normal deletion fails, the script lists those branches and asks for
an additional confirmation:

```text
Type FORCE to confirm.
Press Enter to keep these branches.
> FORCE
```

Only the exact word `FORCE` enables forced deletion:

```bash
git branch --delete --force -- BRANCH_NAME
```

The commit and worktree checks run again before each forced deletion.

## 🧪 Preview mode

```bash
bash clean-local-branches.sh --preview
```

Preview includes:

- GitHub metadata and PR lookups.
- Branch selection and group confirmations.
- An ancestry-based estimate of normal deletion.
- Simulated `FORCE` confirmation when needed.
- Counts of branches that would be deleted or kept.

It also accounts for local upstream branches already marked as deleted
within the same simulation.

Example messages:

```text
Would delete locally: fix/notification
Would require FORCE: feat/local-experiment
Would force-delete locally: feat/local-experiment
```

> Preview never invokes a branch deletion command.
> It does not simulate permissions, locks or hooks.
> Concurrent changes can also make the real outcome differ.

## 🛡️ Safety and limitations

- The script does not run remote deletion commands or modify PRs.
- It does not run `fetch`, `pull`, `push`, `checkout`, `reset` or `clean`.
- Branches used in worktrees are excluded.
- `main`, `master`, `develop` and `development` are excluded.
- Known remote default branches are excluded. Protection of custom default
  names depends on available metadata and discovery order; review any such
  branch if it appears in the selection.
- Your open PRs and PRs closed without merging are skipped when identified.
- An unavailable remote does not prevent listing its local branches.
- PR lookup prefers the newest open PR, otherwise the newest closed PR.
  Reused branch names, multiple PRs and fork workflows can limit identification.
- Another person's PR can still have your additional local commits.
- Normal deletion follows Git's local upstream or `HEAD` ancestry rule.
  It does not prove that a current copy exists on the remote server.
- No automatic backup or rollback is created.
- Deletion removes the local branch and its branch reflog.
  Recovery of commits without another reference is not guaranteed.
- Deletion is performed branch by branch. Interrupting the process can leave
  some branches deleted and others untouched.
- The commit recheck reduces concurrency risk but is separate from deletion.
  Avoid changing candidate branches while cleanup is running.

## ⚡ PR lookup efficiency

The script normally makes one PR request per distinct tracking branch.

It reads up to 100 matching PRs and preserves priority for open PRs.
When that page contains 100 results without an open PR, an additional
open-PR lookup checks for older matches.

Results are cached in memory for the current execution.
Remote metadata is also reused. These API requests use `GET`.

## 🙋 Common questions

**Can it delete branches from GitHub?**

Its deletion commands target local branches only. GitHub requests retrieve
information about users, repositories, branches and PRs.

**Why is a branch purple even though it is merged?**

Purple identifies another or unknown PR author. The status label separately
describes the branch or PR state.

**Why does the PR author say `Unknown`?**

The script could not identify the PR author. The last commit author may still
be available locally and is shown separately.

**Can I clean up branches from a repository I can no longer access?**

Yes. Their local copies can appear as `REMOTE UNAVAILABLE`.
Their remote status and PR authors cannot be verified.

**Does preview guarantee the next real run will succeed?**

No. It estimates the ancestry decision using current local references.
Permissions, locks, hooks and later changes can affect the real operation.
