# 🧹 Local Branch Cleanup

Review and delete **local Git branches** through a simple interactive terminal.

> Remote branches and pull requests are never modified by the script.

## 🚀 Usage

Place [clean-local-branches.sh](./clean-local-branches.sh) inside the repository you want to clean.

**The script location determines the target repository.** Check the `Repository:` line at startup.

| Command | Action |
|---|---|
| `bash clean-local-branches.sh --help` | Show help. |
| `bash clean-local-branches.sh --preview` | Simulate cleanup without deleting branches. |
| `bash clean-local-branches.sh` | Start interactive local cleanup. |

Requires **Bash 4+, Git, GitHub CLI (`gh`), `date`, `dirname`** and an interactive terminal.
Authenticate `gh` to verify PR information.

## 🎨 Branch groups

| Color | Meaning |
|---|---|
| 🔴 Red | Your local creations without a verified merged tip. |
| 🟢 Green | Your local creations whose tip matches the head of a merged PR. |
| 🟣 Purple | Imported remote copies, branches created locally by another user, or unknown ownership. |

Each entry shows its status, remote/PR details, commit age, and either its **local creator** or `Branch origin: TRACKED REMOTE COPY`.

Ownership uses retained local reflog records and your Git email, **not PR or commit authors**.

- A branch created from its current remote upstream with the same name is classified as a remote copy.
- A differently named branch uses its recorded local creator.
- Missing creation records produce `Unknown`.

This identifies local origin, not who originally created the remote branch.

Branches without remote tracking or with unavailable remotes are also included.
Remote copies and branches created by other users can appear even with open or unmerged PRs.

## ✅ How it works

1. Select branch numbers, for example `1 3 5`.
2. Answer `YES / NO` separately for each selected group.
3. The script checks that branches have not changed and are not in use.
4. It attempts normal local deletion.
5. If deletion fails, an additional `FORCE` confirmation is required.

Empty or invalid `YES / NO` answers repeat the question.
Incorrect `FORCE` answers also repeat the question.

Press Enter during branch selection to cancel, or at `FORCE` to keep those branches.

Current branches, branches used in worktrees, common main branches and known remote default branches are excluded.

## 🧪 Preview

Preview simulates group confirmations, normal deletion and `FORCE` when needed.

It checks commit ancestry but does not simulate permissions, locks or hooks.
Actual results can differ.

## ⚠️ Keep in mind

- Deletion affects local branches only.
- Colors describe cleanup groups, not a guarantee of safe deletion.
- Imported copies may contain additional unpublished local commits.
- No automatic backup or rollback is created.
- Deletion can leave commits without a reference; recovery is not guaranteed.
- Confirm `FORCE` only when you accept that risk.
