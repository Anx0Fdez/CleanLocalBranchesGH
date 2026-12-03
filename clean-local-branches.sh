#!/usr/bin/env bash
set -euo pipefail

export GH_PROMPT_DISABLED=1

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

print_heading() {
    local width=${2:-40} separator
    printf -v separator '%*s' "$width" ""
    separator=${separator// /-}
    printf '\n%s\n  %s\n%s\n' "$separator" "$1" "$separator"
}

format_commit_age() {
    local timestamp=$1 reference_time=$2 elapsed value unit future=false
    elapsed=$(( reference_time - timestamp ))
    if (( elapsed < 0 )); then
        elapsed=$(( -elapsed ))
        future=true
    fi

    if (( elapsed < 60 )); then
        value=$elapsed
        unit="s"
    elif (( elapsed < 3600 )); then
        value=$(( elapsed / 60 ))
        unit="min"
    elif (( elapsed < 86400 )); then
        value=$(( elapsed / 3600 ))
        unit="h"
    else
        value=$(( elapsed / 86400 ))
        unit="d"
    fi
    if [[ "$future" == true ]]; then
        printf 'in %d%s' "$value" "$unit"
    else
        printf '%d%s ago' "$value" "$unit"
    fi
}

show_help() {
    print_heading "LOCAL BRANCH CLEANUP" 80
    printf '%s\n' 'Find and interactively delete old LOCAL Git branches.
Remote branches are never deleted.

USAGE
--------------------------------------------------------------------------------
  bash clean-local-branches.sh [OPTION]

COMMANDS
--------------------------------------------------------------------------------
  (no option)  Select branches, review the summary and confirm local deletion.
  --preview   Simulate normal deletion and FORCE prompts without deleting.
  --help, -h  Show this help and exit.

HOW IT WORKS
--------------------------------------------------------------------------------
  1. Check each local branch against its tracking remote using the GitHub API.
     Reuse PR results and normally make one PR request per tracking branch.
  2. List merged branches, deleted remote branches, branches without
     remote tracking or an identifiable PR, branches on unavailable remotes,
     same-name remote copies and branches created locally by another user.
     Each branch shows its tip commit age and local creator or remote-copy origin.
  3. Enter branch numbers separated by spaces, for example: 1 3.
  4. Review the red HIGH RISK group and enter YES / NO.
  5. Review the green MERGED group and enter YES / NO.
  6. Review the purple REMOTE COPIES / OTHER / UNKNOWN group and enter YES / NO.
     Only accepted groups proceed to local deletion.
     Empty or invalid answers repeat the current YES / NO prompt.
  7. If normal deletion fails, type FORCE at the additional confirmation
     to allow forced local deletion.
     Invalid answers repeat the FORCE prompt; Enter keeps the branches.

SAFETY
--------------------------------------------------------------------------------
  - Green MERGED: the local tip matches the head commit of a merged PR.
  - Red HIGH RISK: your local branches without a verified merged tip.
  - Purple REMOTE COPIES / OTHER / UNKNOWN: same-name remote tracking copies,
    branches created locally by someone else, or unverified creator ownership.
    Open PRs and PRs closed without merging are included for remote copies
    and other local creators.
  - Labels describe branch/PR status; colors identify cleanup groups.
  - Local creator comes from a retained branch creation or copy reflog event.
    PR and commit authors do not determine creator ownership.
    Missing creation records produce Unknown; no creator is inferred.
    A creation event from the current remote upstream, with the same branch
    name, is classified as TRACKED REMOTE COPY instead of your own creation.
    A differently named branch still uses its recorded local creator.
    This origin rule does not identify the original remote branch creator.
    Changing Git user.email can change whether a creator is recognized as yours.
  - NO PR FOUND: no PR matched this branch in its tracking repository.
  - No remote tracking does not prove a branch was never published.
  - For your own local creations or unknown creator ownership, open PRs and
    PRs closed without merging are skipped when their status can be verified.
  - REMOTE UNAVAILABLE: required remote metadata and PR status are unavailable.
    The local creator can still be read from the local reflog.
  - PR UNAVAILABLE: the PR lookup failed; merge status is unverified.
  - TIP DIFFERS: the local tip differs from the merged PR; it may be behind
    or ahead. This alone does not prove local-only changes.
  - Main branches, known remote default branches and branches used in worktrees
    are skipped.
  - Colors are disabled for TERM=dumb or when NO_COLOR has a non-empty value.
  - Press Enter at branch selection to cancel, or at FORCE to keep branches.
  - Forced deletion may leave unpublished local commits without a branch.
  - Preview predicts normal deletion from current commit ancestry, then simulates
    FORCE when needed. It never invokes a branch deletion command.
    Permissions, locks, hooks and later changes can alter the real result.

REQUIREMENTS
--------------------------------------------------------------------------------
  Bash 4+, Git, GitHub CLI (gh) and date.
  Preview and cleanup require an interactive terminal.
  GitHub authentication is needed to verify PR status.
  Git user.email is used to recognize your local branch creations.
  Branches on unavailable remotes can still be selected for local deletion.
  Help only prints this text; it performs no Git or GitHub operations.'
}

(( BASH_VERSINFO[0] >= 4 )) || fail "Bash 4 or newer is required."

preview=false
(( $# <= 1 )) || fail "Usage: bash clean-local-branches.sh [--preview | --help]"
case "${1:-}" in
    "") ;;
    --preview) preview=true ;;
    --help|-h) show_help; exit 0 ;;
    *) fail "Usage: bash clean-local-branches.sh [--preview | --help]" ;;
esac

for tool in git gh dirname date; do
    command -v "$tool" >/dev/null || fail "Required command not found: $tool"
done
[[ -t 0 && -t 1 ]] || fail "Run this script in an interactive terminal."

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
root=$(git -C "$script_dir" rev-parse --show-toplevel) \
    || fail "The script must be stored inside its Git repository."
cd -- "$root"

declare -A loaded hosts repositories defaults heads chosen protected_defaults
declare -a branches=() commits=() commit_dates=() reasons=() risks=() statuses=()
declare -a local_creators=() creator_relations=()
declare -a selected=() confirmed=() failed=() choices=()
declare -a merged_selected=() risk_selected=() other_selected=()
declare -a red_order=() green_order=() purple_order=()
declare -a display_order=() display_numbers=() branch_groups=()
declare -A pr_cache group_colors simulated_deleted

color_merged=""
color_danger=""
color_other=""
color_reset=""
if [[ "${TERM:-dumb}" != dumb && -z "${NO_COLOR:-}" ]]; then
    color_merged=$'\033[32m'
    color_danger=$'\033[31m'
    color_other=$'\033[35m'
    color_reset=$'\033[0m'
fi

group_colors[high_risk]=$color_danger
group_colors[merged]=$color_merged
group_colors[other]=$color_other

classify_branch() {
    local index=$1
    if [[ "${creator_relations[$index]}" != self ]]; then
        printf 'other'
    elif [[ "${risks[$index]}" == merged ]]; then
        printf 'merged'
    else
        printf 'high_risk'
    fi
}

load_local_creator() {
    local branch=$1 remote=$2 remote_ref=$3 record
    local creator_name creator_email creator_subject creation_source
    local_creator="Unknown"
    creator_relation=unknown

    record=$(git reflog show --max-count=1 --extended-regexp \
        --grep-reflog='^(branch: Created from |Branch: copied )' \
        --format='%gn%x1f%ge%x1f%gs' "refs/heads/$branch" 2>/dev/null) || return 0
    [[ -n "$record" ]] || return 0
    IFS=$'\x1f' read -r creator_name creator_email creator_subject <<< "$record"

    if [[ "$creator_subject" == "branch: Created from "* ]]; then
        creation_source=${creator_subject#"branch: Created from "}
        if [[ -n "$remote" && "$remote" != "." &&
              "$remote_ref" == "refs/heads/$branch" &&
              ( "$creation_source" == "$remote/$branch" ||
                "$creation_source" == "remotes/$remote/$branch" ||
                "$creation_source" == "refs/remotes/$remote/$branch" ) ]]; then
            creator_relation=remote_copy
            return 0
        fi
    fi

    creator_name=${creator_name//[[:cntrl:]]/?}
    [[ -n "$creator_name" && -n "$creator_email" &&
       "$creator_email" != *[[:cntrl:]]* ]] || return 0
    local_creator=$creator_name

    if [[ -n "$local_user_email" ]]; then
        if [[ "${creator_email,,}" == "${local_user_email,,}" ]]; then
            creator_relation=self
        else
            creator_relation=other
        fi
    fi
}

lookup_pr() {
    local host=$1 repository=$2 remote_branch=$3 key recent_pr
    local -a pulls=(gh api --method GET --hostname "$host"
        "repos/$repository/pulls"
        -f "head=${repository%%/*}:$remote_branch"
        -f sort=created -f direction=desc --jq '
            def describe:
                [
                    (if .state == "open" then "OPEN"
                     elif .merged_at != null then "MERGED"
                     else "CLOSED" end),
                    (.number | tostring), (.head.sha // "-")
                ] | join("\u001f");
            if length == 0 then "NONE"
            elif any(.[]; .state == "open") then
                (map(select(.state == "open"))[0] | describe)
            elif length == 100 then
                "CHECK_OPEN\u001f" + (.[0] | describe)
            else .[0] | describe
            end
        ')

    key="$host/$repository:$remote_branch"
    if [[ -n "${pr_cache[$key]:-}" ]]; then
        pr=${pr_cache[$key]}
        return 0
    fi

    if ! pr=$("${pulls[@]}" -f state=all -f per_page=100 2>/dev/null); then
        printf 'Cannot check PRs for %s; listing as PR UNAVAILABLE.\n' "$remote_branch"
        pr=UNAVAILABLE
    elif [[ "$pr" == CHECK_OPEN$'\x1f'* ]]; then
        recent_pr=${pr#*$'\x1f'}
        if ! pr=$("${pulls[@]}" -f state=open -f per_page=1 2>/dev/null); then
            printf 'Cannot check open PRs for %s; listing as PR UNAVAILABLE.\n' "$remote_branch"
            pr=UNAVAILABLE
        elif [[ "$pr" == NONE ]]; then
            pr=$recent_pr
        fi
    fi
    pr_cache[$key]=$pr
}

load_remote() {
    local remote=$1 url address host repository default_branch remote_heads

    url=$(git remote get-url "$remote" 2>/dev/null) || return 1
    url=${url%/}
    url=${url%.git}

    case "$url" in
        https://*/*)
            address=${url#https://}
            host=${address%%/*}
            repository=${address#*/}
            ;;
        ssh://git@*/*)
            address=${url#ssh://git@}
            host=${address%%/*}
            repository=${address#*/}
            ;;
        git@*:*)
            address=${url#git@}
            host=${address%%:*}
            repository=${address#*:}
            ;;
        *)
            return 1
            ;;
    esac

    [[ "$host" =~ ^[A-Za-z0-9.-]+$ ]] || return 1
    [[ "$repository" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || return 1

    default_branch=$(gh api --method GET --hostname "$host" \
        "repos/$repository" --jq '.default_branch' 2>/dev/null) || return 1
    [[ -n "$default_branch" && "$default_branch" != null ]] || return 1
    defaults[$remote]=$default_branch
    protected_defaults[$default_branch]=yes

    remote_heads=$(gh api --method GET --hostname "$host" \
        "repos/$repository/branches" -f per_page=100 \
        --paginate --jq '.[].name' 2>/dev/null) || return 1

    hosts[$remote]=$host
    repositories[$remote]=$repository
    heads[$remote]=$'\n'"$remote_heads"$'\n'
}

unchanged_and_unused() {
    local index=$1 branch current worktree
    branch=${branches[$index]}

    current=$(git rev-parse --verify "refs/heads/$branch" 2>/dev/null) \
        || return 1
    [[ "$current" == "${commits[$index]}" ]] || return 1

    worktree=$(git for-each-ref --format='%(worktreepath)' \
        "refs/heads/$branch") || return 1
    [[ -z "$worktree" ]]
}

normal_deletion_check() {
    local index=$1 branch upstream reference="" status
    branch=${branches[$index]}
    upstream=$(git for-each-ref --format='%(upstream)' \
        "refs/heads/$branch") || return 2

    if [[ -n "$upstream" && -z "${simulated_deleted[$upstream]:-}" ]]; then
        reference=$(git rev-parse --verify "${upstream}^{commit}" 2>/dev/null) \
            || reference=""
    fi
    if [[ -z "$reference" ]]; then
        reference=$(git rev-parse --verify 'HEAD^{commit}' 2>/dev/null) \
            || return 1
    fi
    if git merge-base --is-ancestor "${commits[$index]}" "$reference" 2>/dev/null; then
        return 0
    else
        status=$?
    fi
    (( status == 1 )) && return 1
    return 2
}

print_heading "LOCAL BRANCH CLEANUP"
mode_label="LOCAL DELETION"
if [[ "$preview" == true ]]; then
    mode_label="PREVIEW - no deletion"
fi
printf 'Repository: %s\nMode:       %s\n' "$root" "$mode_label"
local_user_email=$(git config --get user.email 2>/dev/null) || local_user_email=""
if [[ -z "$local_user_email" ]]; then
    printf 'Git user.email is unavailable; local creator ownership will be unknown.\n'
fi

remote_default_refs=$(git for-each-ref \
    --format='%(refname:strip=2)%1f%(symref)' refs/remotes) \
    || fail "Cannot inspect known remote default branches."
while IFS=$'\x1f' read -r remote_ref symbolic_ref; do
    [[ "$remote_ref" == */HEAD ]] || continue
    remote_name=${remote_ref%/HEAD}
    [[ "$symbolic_ref" == "refs/remotes/$remote_name/"* ]] || continue
    default_branch=${symbolic_ref#"refs/remotes/$remote_name/"}
    [[ -n "$default_branch" ]] || continue
    protected_defaults[$default_branch]=yes
    defaults[$remote_name]=$default_branch
done <<< "$remote_default_refs"

reference_time=$(date +%s) || fail "Cannot read current time."
refs=$(git for-each-ref \
    --format='%(refname:short)%1f%(objectname)%1f%(worktreepath)%1f%(upstream:remotename)%1f%(upstream:remoteref)%1f%(committerdate:unix)' \
    refs/heads) || fail "Cannot list local branches."

while IFS=$'\x1f' read -r branch commit worktree remote remote_ref commit_date; do
    commit_date=$(format_commit_age "$commit_date" "$reference_time")
    [[ -n "$branch" && -z "$worktree" ]] || continue
    case "$branch" in
        main|master|develop|development) continue ;;
    esac
    [[ -z "${protected_defaults[$branch]:-}" ]] || continue
    load_local_creator "$branch" "$remote" "$remote_ref"
    if [[ -z "$remote" || "$remote" == "." ]]; then
        branches+=("$branch")
        commits+=("$commit")
        commit_dates+=("$commit_date")
        reasons+=("NO REMOTE TRACKING; publication and merge status unverified")
        risks+=(local)
        statuses+=("NO TRACKING")
        local_creators+=("$local_creator")
        creator_relations+=("$creator_relation")
        continue
    fi
    [[ "$remote_ref" == refs/heads/* ]] || continue

    remote_branch=${remote_ref#refs/heads/}
    [[ "$remote_branch" != "${defaults[$remote]:-}" ]] || continue

    if [[ -z "${loaded[$remote]:-}" ]]; then
        if load_remote "$remote"; then
            loaded[$remote]=yes
        else
            loaded[$remote]=no
            printf 'Remote %s unavailable; listing LOCAL branches as REMOTE UNAVAILABLE.\n' "$remote"
        fi
    fi
    [[ "$branch" != "${defaults[$remote]:-}" ]] || continue
    [[ "$remote_branch" != "${defaults[$remote]:-}" ]] || continue

    if [[ "${loaded[$remote]}" != yes ]]; then
        branches+=("$branch")
        commits+=("$commit")
        commit_dates+=("$commit_date")
        reasons+=("$remote: repository or API unavailable; merge not verified")
        risks+=(unverified)
        statuses+=("REMOTE UNAVAILABLE")
        local_creators+=("$local_creator")
        creator_relations+=("$creator_relation")
        continue
    fi

    host=${hosts[$remote]}
    repository=${repositories[$remote]}
    printf 'Checking %s on %s...\n' "$branch" "$remote"

    lookup_pr "$host" "$repository" "$remote_branch"

    IFS=$'\x1f' read -r pr_state pr_number pr_head <<< "$pr"

    risk=unverified
    status="UNVERIFIED"
    case "$pr_state" in
        OPEN)
            if [[ "$creator_relation" != other &&
                  "$creator_relation" != remote_copy ]]; then
                printf 'Skipping %s: OPEN PR #%s; local creator: %s.\n' \
                    "$branch" "$pr_number" "$local_creator"
                continue
            fi
            reason="OPEN PR #$pr_number"
            status="OPEN PR"
            ;;
        CLOSED)
            if [[ "$creator_relation" != other &&
                  "$creator_relation" != remote_copy ]]; then
                printf 'Skipping %s: unmerged CLOSED PR #%s; local creator: %s.\n' \
                    "$branch" "$pr_number" "$local_creator"
                continue
            fi
            reason="CLOSED #$pr_number; not merged"
            status="NOT MERGED"
            ;;
        MERGED)
            reason="MERGED #$pr_number"
            if [[ "$commit" == "$pr_head" ]]; then
                risk=merged
                status="MERGED"
            else
                reason+="; local tip differs from merged PR"
                status="TIP DIFFERS"
            fi
            ;;
        NONE)
            reason="no PR found for this tracking branch"
            status="NO PR FOUND"
            ;;
        UNAVAILABLE)
            reason="PR lookup unavailable; merge not verified"
            status="PR UNAVAILABLE"
            ;;
        *)
            printf 'Skipping %s: unexpected PR response.\n' "$branch"
            continue
            ;;
    esac

    if [[ "${heads[$remote]}" != *$'\n'"$remote_branch"$'\n'* ]]; then
        reason="${reason:+$reason; }remote branch deleted"
    fi
    [[ -n "$reason" ]] || continue
    if [[ "$pr_state" == NONE ]]; then
        reason+="; merge not verified"
    fi

    index=${#branches[@]}
    branches+=("$branch")
    commits+=("$commit")
    commit_dates+=("$commit_date")
    reasons+=("$remote: $reason")
    risks+=("$risk")
    statuses+=("$status")
    local_creators+=("$local_creator")
    creator_relations+=("$creator_relation")
done <<< "$refs"

if (( ${#branches[@]} == 0 )); then
    print_heading "RESULT"
    printf 'No eligible local branches found.\n'
    exit 0
fi

for index in "${!branches[@]}"; do
    group=$(classify_branch "$index")
    branch_groups[$index]=$group
    case "$group" in
        high_risk) red_order+=("$index") ;;
        merged) green_order+=("$index") ;;
        other) purple_order+=("$index") ;;
    esac
done
display_order=("${red_order[@]}" "${green_order[@]}" "${purple_order[@]}")

print_heading "1. SELECT LOCAL BRANCHES"
printf '%sHIGH RISK%s: your local branches without a verified merged tip.\n' \
    "$color_danger" "$color_reset"
printf '%sMERGED%s: local tip verified against a merged PR.\n' \
    "$color_merged" "$color_reset"
printf '%sREMOTE COPIES / OTHER / UNKNOWN%s: remote copies or other/unverified local creators.\n' \
    "$color_other" "$color_reset"
printf '\nAvailable branches: %s\n\n' "${#branches[@]}"
display_number=0
for index in "${display_order[@]}"; do
    display_number=$(( display_number + 1 ))
    display_numbers[$index]=$display_number
    group=${branch_groups[$index]}
    color=${group_colors[$group]}
    printf '  %s[%2d] (%s) %s%s\n' "$color" \
        "$display_number" "${statuses[$index]}" "${branches[$index]}" "$color_reset"
    printf '       %s\n       Last commit: %s\n' \
        "${reasons[$index]}" "${commit_dates[$index]}"
    if [[ "${creator_relations[$index]}" == remote_copy ]]; then
        printf '       Branch origin: TRACKED REMOTE COPY\n\n'
    else
        printf '       Local creator: %s\n\n' "${local_creators[$index]}"
    fi
done

printf 'Choose numbers separated by spaces (e.g. 1 3 7).\nPress Enter to cancel.\n> '
IFS= read -r selection || exit 0
read -r -a choices <<< "$selection"
(( ${#choices[@]} > 0 )) || exit 0

branch_count=${#branches[@]}
for choice in "${choices[@]}"; do
    [[ "$choice" =~ ^[1-9][0-9]*$ && ${#choice} -le ${#branch_count} ]] \
        || fail "Invalid branch number: $choice"
    (( choice <= branch_count )) || fail "Invalid branch number: $choice"
    index=${display_order[$(( choice - 1 ))]}
    [[ "${chosen[$index]:-}" != yes ]] || continue
    chosen[$index]=yes
    selected+=("$index")
done

print_heading "2. CONFIRM SELECTION"
for index in "${selected[@]}"; do
    case "${branch_groups[$index]}" in
        high_risk) risk_selected+=("$index") ;;
        merged) merged_selected+=("$index") ;;
        other) other_selected+=("$index") ;;
    esac
done

if [[ "$preview" == true ]]; then
    printf 'Simulation only. No branches will be deleted.\n'
fi

for group in high_risk merged other; do
    if [[ "$group" == merged ]]; then
        group_indices=("${merged_selected[@]}")
        question="Do you want to delete these merged LOCAL branches?"
    elif [[ "$group" == other ]]; then
        group_indices=("${other_selected[@]}")
        question="Do you want to delete these imported LOCAL branches or branches with other/unknown creators?"
    else
        group_indices=("${risk_selected[@]}")
        question="Do you want to delete these HIGH RISK LOCAL branches?"
    fi
    (( ${#group_indices[@]} > 0 )) || continue
    color=${group_colors[$group]}

    printf '\n%s\n%s%s%s\n\n' \
        '----------------------------------------' "$color" "$question" "$color_reset"
    for index in "${group_indices[@]}"; do
        printf '%s  %d. (%s) %s%s\n' "$color" \
            "${display_numbers[$index]}" "${statuses[$index]}" "${branches[$index]}" "$color_reset"
    done
    if [[ "$group" != merged ]]; then
        printf '\n%s%s\n%s%s\n' "$color" \
            'WARNING: these branches may contain work available only locally.' \
            'Deleting them may lose commits. Recovery is not guaranteed.' \
            "$color_reset"
    fi
    while true; do
        printf '\nYES / NO\n> '
        IFS= read -r confirmation || exit 0
        case "${confirmation^^}" in
            YES|Y)
                confirmed+=("${group_indices[@]}")
                break
                ;;
            NO|N)
                break
                ;;
            *)
                printf 'Invalid answer. Please enter YES or NO.\n'
                ;;
        esac
    done
done

if (( ${#confirmed[@]} == 0 )); then
    if [[ "$preview" == true ]]; then
        print_heading "PREVIEW COMPLETE"
        printf 'Branches accepted for simulated deletion: 0\nNo branches were deleted.\n'
    else
        printf '\nNo branches were confirmed. Nothing was deleted.\n'
    fi
    exit 0
fi

if [[ "$preview" == true ]]; then
    print_heading "3. SIMULATE LOCAL DELETION"
    printf 'Ancestry check only; permissions, locks and hooks are not simulated.\n'
else
    print_heading "3. DELETE LOCAL BRANCHES"
fi
deleted=0
for index in "${confirmed[@]}"; do
    if ! unchanged_and_unused "$index"; then
        printf 'Kept %s: branch changed or is in use.\n' "${branches[$index]}"
        continue
    fi

    if [[ "$preview" == true ]]; then
        if normal_deletion_check "$index"; then
            printf 'Would delete locally: %s\n' "${branches[$index]}"
            simulated_deleted["refs/heads/${branches[$index]}"]=yes
            deleted=$(( deleted + 1 ))
        else
            check_status=$?
            if (( check_status == 1 )); then
                printf 'Would require FORCE: %s\n' "${branches[$index]}"
                failed+=("$index")
            else
                printf 'Kept %s: cannot assess normal deletion.\n' "${branches[$index]}"
            fi
        fi
        continue
    fi

    if git branch --delete -- "${branches[$index]}"; then
        deleted=$(( deleted + 1 ))
    else
        failed+=("$index")
    fi
done

if (( ${#failed[@]} > 0 )); then
    if [[ "$preview" == true ]]; then
        force_summary=$'Normal deletion would require FORCE for these LOCAL branches:\n\n'
    else
        force_summary=$'Normal deletion failed for these LOCAL branches:\n\n'
    fi
    for index in "${failed[@]}"; do
        force_summary+="${branches[$index]} (${commits[$index]:0:12})"$'\n'
    done
    force_summary+=$'\nForce deletion may leave unpublished local commits'
    force_summary+=$'\nwithout a branch. A merged PR or deleted remote branch'
    force_summary+=$'\ndoes not prove all local commits were preserved.'
    force_summary+=$'\n\nForce-delete these local branches?'

    print_heading "${color_danger}FORCE DELETE: ADDITIONAL CONFIRMATION${color_reset}"
    printf '%s\n' "$force_summary"
    while true; do
        printf 'Type FORCE to confirm.\nPress Enter to keep these branches.\n> '
        if ! IFS= read -r confirmation; then
            confirmation=""
            break
        fi
        case "$confirmation" in
            FORCE|"")
                break
                ;;
            *)
                printf 'Invalid answer. Please type FORCE or press Enter.\n'
                ;;
        esac
    done
    if [[ "$confirmation" == FORCE ]]; then
        for index in "${failed[@]}"; do
            if ! unchanged_and_unused "$index"; then
                printf 'Kept %s: branch changed or is in use.\n' \
                    "${branches[$index]}"
                continue
            fi
            if [[ "$preview" == true ]]; then
                printf 'Would force-delete locally: %s\n' "${branches[$index]}"
                simulated_deleted["refs/heads/${branches[$index]}"]=yes
                deleted=$(( deleted + 1 ))
            elif git branch --delete --force -- "${branches[$index]}"; then
                deleted=$(( deleted + 1 ))
            else
                printf 'Could not delete %s; branch kept.\n' \
                    "${branches[$index]}" >&2
            fi
        done
    fi
fi

if [[ "$preview" == true ]]; then
    print_heading "PREVIEW COMPLETE"
    printf 'Branches accepted for simulated deletion: %s\n' "${#confirmed[@]}"
    printf '  Would delete locally: %s\n  Would keep:           %s\n' \
        "$deleted" "$(( ${#selected[@]} - deleted ))"
    printf 'No branches were deleted.\n'
    exit 0
fi

print_heading "RESULT"
printf '  Deleted locally: %s\n  Kept:            %s\n' \
    "$deleted" "$(( ${#selected[@]} - deleted ))"
