# SessionStart hook - checks repo initialization and injects PR context
# Outputs JSON with additionalContext to inject into Claude's context

param()

$ErrorActionPreference = "SilentlyContinue"

# Check if we're in a git repo
$gitRoot = $env:CLAUDE_PROJECT_DIR
if (-not $gitRoot) {
    $gitRoot = git rev-parse --show-toplevel 2>$null
}

if (-not $gitRoot -or -not (Test-Path "$gitRoot/.git")) {
    exit 0  # Not a git repo, skip all checks
}

$contextParts = @()

# ============================================
# PART 1: Check for open PR with review comments
# ============================================

$currentBranch = git branch --show-current 2>$null

if ($currentBranch -match "^(feature|fix|bugfix)/") {
    # Check if there's an open PR for this branch
    $prJson = gh pr view --json number,state,url,title 2>$null

    if ($LASTEXITCODE -eq 0) {
        $pr = $prJson | ConvertFrom-Json

        if ($pr.state -eq "OPEN") {
            $prNumber = $pr.number
            $prUrl = $pr.url
            $prTitle = $pr.title

            # Check for review comments
            $comments = gh api "repos/{owner}/{repo}/pulls/$prNumber/comments" 2>$null | ConvertFrom-Json
            $reviews = gh api "repos/{owner}/{repo}/pulls/$prNumber/reviews" 2>$null | ConvertFrom-Json

            $reviewComments = @()

            # Collect inline comments from Claude/bots
            foreach ($comment in $comments) {
                $isFromBot = $comment.user.login -match "claude|bot"
                if ($isFromBot) {
                    $reviewComments += @{
                        type = "inline"
                        path = $comment.path
                        line = $comment.line
                        body = $comment.body
                        author = $comment.user.login
                    }
                }
            }

            # Collect review-level comments
            foreach ($review in $reviews) {
                if (($review.state -eq "CHANGES_REQUESTED" -or $review.state -eq "COMMENTED") -and $review.body) {
                    $isFromBot = $review.user.login -match "claude|bot"
                    if ($isFromBot) {
                        $reviewComments += @{
                            type = "review"
                            state = $review.state
                            body = $review.body
                            author = $review.user.login
                        }
                    }
                }
            }

            if ($reviewComments.Count -gt 0) {
                $commentList = ""
                foreach ($c in $reviewComments) {
                    if ($c.type -eq "inline") {
                        $commentList += "`n- [$($c.path):$($c.line)] $($c.author): $($c.body)"
                    } else {
                        $commentList += "`n- [Review: $($c.state)] $($c.author): $($c.body)"
                    }
                }

                $contextParts += @"
OPEN PR WITH REVIEW COMMENTS: PR #$prNumber - $prTitle
URL: $prUrl

Review comments to address:
$commentList

Your task: Address these review comments by:
1. Reading each comment carefully
2. Making the requested changes
3. Committing with message: "Review: Address feedback"
4. Pushing the changes

The Stop hook will verify comments are addressed before allowing you to stop.
"@
            } else {
                $contextParts += @"
OPEN PR: PR #$prNumber - $prTitle
URL: $prUrl
Status: Waiting for review or user approval (no unaddressed comments)
"@
            }
        }
    }
}

# ============================================
# PART 2: Check repo initialization
# ============================================

$missing = @()

# Check 1: Architecture documentation
$archDir = "$gitRoot/docs/architecture"
if (-not (Test-Path $archDir)) {
    $missing += "docs/architecture/ (component specifications)"
}

# Check 2: Project CLAUDE.md
$projectClaude = "$gitRoot/.claude/CLAUDE.md"
$altProjectClaude = "$gitRoot/CLAUDE.md"
if (-not (Test-Path $projectClaude) -and -not (Test-Path $altProjectClaude)) {
    $missing += ".claude/CLAUDE.md (project-specific patterns)"
}

# Check 3: Commands.json (build/test/deploy)
$commandsFile = "$gitRoot/.claude/commands.json"
if (-not (Test-Path $commandsFile)) {
    $missing += ".claude/commands.json (build/test commands)"
}

if ($missing.Count -gt 0) {
    $missingList = $missing -join ", "
    $contextParts += @"
REPO INITIALIZATION NEEDED: This repository is missing: $missingList.

Before proceeding with the user's request, inform them:
- This repo is not fully initialized for the Claude workflow
- Missing: $missingList
- They can say 'Initialize this repo' to set up architecture docs, commands.json, and project CLAUDE.md
- Or they can continue with their request

See 'Repo Initialization' section in global CLAUDE.md for the full process.
"@
}

# ============================================
# PART 3: Check for active plan
# ============================================

$plansDir = Join-Path $env:USERPROFILE ".claude/plans"
if (Test-Path $plansDir) {
    $planFile = Get-ChildItem -Path $plansDir -Filter "*.md" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1

    if ($planFile) {
        $planContent = Get-Content $planFile.FullName -Raw -ErrorAction SilentlyContinue
        $planAge = (Get-Date) - $planFile.LastWriteTime

        # Only mention plan if it's recent (less than 7 days old)
        if ($planAge.TotalDays -lt 7) {
            # Count completed vs total items
            $checkedCount = ([regex]::Matches($planContent, "- \[x\] ")).Count
            $uncheckedCount = ([regex]::Matches($planContent, "- \[ \] ")).Count
            $totalCount = $checkedCount + $uncheckedCount

            if ($totalCount -gt 0) {
                $contextParts += @"
ACTIVE PLAN: $($planFile.Name)
Progress: $checkedCount / $totalCount items completed
Plan file: $($planFile.FullName)

The Stop hook will verify plan completion before allowing PR creation.
"@
            }
        }
    }
}

# ============================================
# Output combined context
# ============================================

if ($contextParts.Count -gt 0) {
    $fullContext = $contextParts -join "`n`n---`n`n"

    $output = @{
        hookSpecificOutput = @{
            additionalContext = $fullContext
        }
    } | ConvertTo-Json -Compress

    Write-Output $output
}

exit 0
