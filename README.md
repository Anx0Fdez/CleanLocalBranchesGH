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
| 🔴 Red | Your merged PRs whose local commit differs from the PR head. |
| 🟢 Green | Your merged PRs whose local commit matches the PR head. |
| 🟣 Purple | Local branches with another or unknown PR author. |

Each entry shows its status, commit age, PR author and last commit author.

Branches without remote tracking or with unavailable remotes are also included.

## ✅ How it works

1. Select branch numbers, for example `1 3 5`.
2. Answer `YES / NO` separately for each selected group.
3. The script checks that branches have not changed and are not in use.
4. It attempts normal local deletion.
5. If deletion fails, an additional `FORCE` confirmation is required.

Empty or invalid `YES / NO` answers repeat the question.
Press Enter during branch selection to cancel.

## 🧪 Preview

Preview simulates group confirmations, normal deletion and `FORCE` when needed.

It checks commit ancestry but does not simulate permissions, locks or hooks.
Actual results can differ.

## ⚠️ Keep in mind

- Deletion affects local branches only.
- Another author's PR may still contain your additional local commits.
- No automatic backup or rollback is created.
- Deleting a branch can leave local commits without a reference.
- Confirm `FORCE` only when you accept that risk.
