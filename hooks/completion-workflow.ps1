# Stop hook - Decision tree for task completion workflow (with local self-review)
# Exit 0: Allow stop
# Exit 2: Block stop (continue working)
#
# Decision tree:
# 1. Not on feature/fix/bugfix branch? -> Allow stop (skip review process)
# 2. Open PR exists with unaddressed comments? -> Block stop, address them
# 2.5. Open PR exists with no review? -> Block stop, do self-review via GitHub API
# 3. Open PR exists with review, no unaddressed comments? -> Allow stop (waiting for user)
# 4. No PR yet - check plan status:
#    - Has actionable items (not WAITING)? -> Block stop, complete them or mark WAITING
#    - All unchecked items are WAITING? -> Allow stop (blocked on user input)
#    - No unchecked items? -> Continue to tests
# 5. Tests pass? -> If no, block stop and fix tests
# 6. All checks pass -> Create PR, block stop to trigger self-review
#
# WAITING STATE:
# To mark a plan item as blocked on user input, prefix with "WAITING:":
#   - [ ] WAITING: Task description - what input is needed from user
# Items marked WAITING don't block stop. Remove prefix when user provides input.

param()

$ErrorActionPreference = "SilentlyContinue"

# Debug logging to file (helps diagnose hook visibility issues)
$debugLogFile = Join-Path $env:TEMP "claude-stop-hook-debug.log"
function Write-DebugLog {
    param([string]$Message)
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss.fff"
    Add-Content -Path $debugLogFile -Value "[$timestamp] $Message" -ErrorAction SilentlyContinue
}

Write-DebugLog "=== Hook started ==="

# Status log - accumulates messages to include in any blocking output
$script:statusLog = @()
function Add-Status {
    param([string]$Message)
    $script:statusLog += $Message
    Write-DebugLog "STATUS: $Message"
    [Console]::Error.WriteLine($Message)
}

function Get-StatusSummary {
    if ($script:statusLog.Count -eq 0) { return "" }
    return "`n`n=== Hook Progress ===`n" + ($script:statusLog -join "`n")
}

# Helper function to clear block tracking and exit successfully
function Exit-AllowStop {
    $blockTrackFile = Join-Path $env:TEMP "claude-stop-hook-blocks.txt"
    Remove-Item $blockTrackFile -Force -ErrorAction SilentlyContinue
    exit 0
}

# Helper function to output JSON context for Claude
# IMPORTANT: Stop hooks require exit code 0 for JSON to be processed
# Format: {"decision": "block", "reason": "..."} or {"decision": null} to allow
function Send-ClaudeContext {
    param([string]$Message, [bool]$Block = $false)

    Write-DebugLog "Send-ClaudeContext called, Block=$Block"

    # Prepend status summary to message for visibility
    $statusSummary = Get-StatusSummary
    $fullMessage = $Message + $statusSummary

    Write-DebugLog "Message length: $($fullMessage.Length) chars"

    if ($Block) {
        $output = @{
            decision = "block"
            reason = $fullMessage
        } | ConvertTo-Json -Compress
    } else {
        $output = @{
            decision = $null
        } | ConvertTo-Json -Compress
    }

    Write-DebugLog "JSON output length: $($output.Length) chars"
    Write-DebugLog "JSON preview: $($output.Substring(0, [Math]::Min(200, $output.Length)))..."

    # Write JSON to stdout - Claude Code processes this when exit code is 0
    Write-Output $output

    if ($Block) {
        Write-DebugLog "Blocking stop (exit 0 with decision=block)"
        # Track this block for loop prevention
        $blockTrackFile = Join-Path $env:TEMP "claude-stop-hook-blocks.txt"
        $now = Get-Date
        Add-Content -Path $blockTrackFile -Value $now.ToString("o") -ErrorAction SilentlyContinue
    } else {
        Write-DebugLog "Allowing stop (exit 0 with decision=null)"
        # Clear block tracking on successful stop
        $blockTrackFile = Join-Path $env:TEMP "claude-stop-hook-blocks.txt"
        Remove-Item $blockTrackFile -Force -ErrorAction SilentlyContinue
    }

    # Always exit 0 so JSON is processed by Claude Code
    exit 0
}

# Check if in a git repo
$gitRoot = git rev-parse --show-toplevel 2>$null
if (-not $gitRoot) {
    Write-DebugLog "Not in git repo, allowing stop"
    exit 0  # Not in git repo, allow stop
}
Write-DebugLog "Git root: $gitRoot"

# LOOP PREVENTION: Track consecutive blocks to prevent infinite loops
# If blocked 3+ times in 60 seconds without user input, allow stop
$blockTrackFile = Join-Path $env:TEMP "claude-stop-hook-blocks.txt"
$now = Get-Date
$recentBlocks = @()

if (Test-Path $blockTrackFile) {
    $lines = Get-Content $blockTrackFile -ErrorAction SilentlyContinue
    foreach ($line in $lines) {
        $blockTime = [DateTime]::Parse($line)
        # Keep only blocks from the last 60 seconds
        if (($now - $blockTime).TotalSeconds -lt 60) {
            $recentBlocks += $blockTime
        }
    }
}

# If we've blocked 3+ times in the last 60 seconds, there's likely a loop
if ($recentBlocks.Count -ge 3) {
    Add-Status("Loop detected ($($recentBlocks.Count) blocks in 60s) - allowing stop to prevent infinite loop")
    # Clear the tracking file
    Remove-Item $blockTrackFile -Force -ErrorAction SilentlyContinue
    exit 0
}

# Get current branch
$currentBranch = git branch --show-current 2>$null
Write-DebugLog "Current branch: $currentBranch"

# DECISION 1: Not on a feature/fix/bugfix branch? Allow stop.
if ($currentBranch -notmatch "^(feature|fix|bugfix)/") {
    Write-DebugLog "Not on feature branch, allowing stop"
    # On main/master or other branch - skip review workflow
    exit 0
}
Write-DebugLog "On feature branch, continuing workflow"

# Use Add-Status for visibility in Claude's output
Add-Status "=== Completion Workflow Check ==="
Add-Status "Branch: $currentBranch"

# Check if there's an open PR for this branch
$prJson = gh pr view --json number,state,url,reviewDecision,reviews 2>$null
$prExists = $LASTEXITCODE -eq 0

if ($prExists) {
    $pr = $prJson | ConvertFrom-Json
    $prNumber = $pr.number
    $prUrl = $pr.url
    $prState = $pr.state

    Add-Status "PR #$prNumber exists ($prState)"

    if ($prState -eq "MERGED" -or $prState -eq "CLOSED") {
        # PR is done, allow stop
        Exit-AllowStop
    }

    # DECISION 2: Check for blocking review comments (CHANGES_REQUESTED only)
    # Get all review comments and check if any need response
    $comments = gh api "repos/{owner}/{repo}/pulls/$prNumber/comments" 2>$null | ConvertFrom-Json
    $reviews = gh api "repos/{owner}/{repo}/pulls/$prNumber/reviews" 2>$null | ConvertFrom-Json

    # Only CHANGES_REQUESTED reviews block stop
    # COMMENTED and APPROVED reviews are informational and don't block
    $unaddressedComments = @()
    $hasAnyReview = $false

    # Check if any reviews exist (including COMMENTED/APPROVED)
    if ($reviews.Count -gt 0) {
        $hasAnyReview = $true
    }

    # Only add CHANGES_REQUESTED reviews to unaddressed list
    foreach ($review in $reviews) {
        if ($review.state -eq "CHANGES_REQUESTED" -and $review.body) {
            $unaddressedComments += @{
                type = "review"
                state = $review.state
                body = $review.body
                author = $review.user.login
            }
        }
    }

    # For inline comments, only include them if they're part of a CHANGES_REQUESTED review
    # (We'll skip inline comments for now since they're typically part of review-level feedback)

    if ($unaddressedComments.Count -gt 0) {
        # Format CHANGES_REQUESTED comments for Claude to address
        $commentList = ""
        foreach ($c in $unaddressedComments) {
            $commentList += "`n- [Review: $($c.state)] $($c.author): $($c.body)"
        }

        $message = @"
CHANGES REQUESTED on PR #$prNumber ($prUrl):
$commentList

These reviews are blocking and require changes:
1. Read each CHANGES_REQUESTED review carefully
2. Make the required changes
3. Commit with message: "Review: Address requested changes"
4. Push the changes
5. Try stopping again

Note: COMMENTED reviews are informational and don't block stop.
Do NOT create a new PR - update the existing one.
"@

        Add-Status("Found $($unaddressedComments.Count) blocking reviews (CHANGES_REQUESTED)")
        Send-ClaudeContext -Message $message -Block $true
    }

    # DECISION 2.5: PR exists but no review yet -> do self-review now
    if (-not $hasAnyReview) {
        $message = @"
PR NEEDS SELF-REVIEW: PR #$prNumber ($prUrl)

Perform an iterative self-review of this PR:

1. Review the changes: gh pr diff $prNumber
2. Post a COMMENT review documenting your findings (for visibility):
   gh api repos/{owner}/{repo}/pulls/$prNumber/reviews -f event=COMMENT -f body="<review>"
   - Review for: code quality, bugs, edge cases, test coverage, architecture alignment
   - List any issues found that need fixing
3. IF ISSUES WERE FOUND in your review:
   - Fix each issue in the code
   - Commit with descriptive message: git commit -m "Review: <fix description>"
   - Push: git push
   - Return to step 1 and review again (post another COMMENT with new findings)
4. WHEN NO MORE ISSUES are found:
   - Post a final COMMENT review confirming the PR is ready for user review
   - Try stopping again

IMPORTANT:
- Do NOT try to APPROVE - you cannot approve your own PR
- Always post findings as COMMENT in PR first (for visibility/focus)
- Then fix those issues, then review again
- Repeat until clean
"@

        Add-Status("PR exists but no review yet - requesting self-review")
        Send-ClaudeContext -Message $message -Block $true
    }

    # DECISION 3: PR exists, has review, no unaddressed comments -> waiting for user approval
    Add-Status("PR exists with review complete, no unaddressed comments - waiting for user approval")
    Exit-AllowStop
}

# No PR exists yet - continue with verification workflow
Add-Status("No PR exists yet - checking completion status")

# DECISION 4: Check if plan is complete (with WAITING state support)
# Look for the plan file that matches the current branch
$plansDir = Join-Path $env:USERPROFILE ".claude/plans"
$planFile = $null

if (Test-Path $plansDir) {
    # Extract branch topic from branch name (e.g., "per-person-segmentation" from "feature/plan-per-person-segmentation")
    $branchTopic = $currentBranch -replace "^(feature|fix|bugfix)/", "" -replace "^plan-", "" -replace "-", " "
    $branchKeywords = $branchTopic.ToLower() -split "\s+" | Where-Object { $_.Length -gt 3 }

    Write-DebugLog "Branch topic: $branchTopic, keywords: $($branchKeywords -join ', ')"

    # Try to find a plan file that matches the branch topic
    $allPlans = Get-ChildItem -Path $plansDir -Filter "*.md" -ErrorAction SilentlyContinue

    foreach ($plan in $allPlans) {
        $content = Get-Content $plan.FullName -Raw -ErrorAction SilentlyContinue
        if (-not $content) { continue }

        # Extract plan title from first heading
        $planTitle = ""
        if ($content -match "(?m)^#\s+(.+?)[\r\n]") {
            $planTitle = $Matches[1].ToLower()
        }

        # Check if branch keywords appear in plan title
        $matchCount = 0
        foreach ($keyword in $branchKeywords) {
            if ($planTitle -match [regex]::Escape($keyword)) {
                $matchCount++
            }
        }

        # If at least half the keywords match (and at least 2 match), use this plan
        $minMatches = [Math]::Max(2, [Math]::Ceiling($branchKeywords.Count / 2))
        if ($matchCount -ge $minMatches) {
            $planFile = $plan
            Write-DebugLog "Found matching plan: $($plan.Name) (matched $matchCount keywords)"
            break
        }
    }

    # If no match found, don't use any plan (avoid false positives from unrelated plans)
    if (-not $planFile) {
        Write-DebugLog "No plan file matches branch topic '$branchTopic' - skipping plan check"
    }
}

$waitingItems = @()
$actionableItems = @()

if ($planFile) {
    Write-DebugLog "Found plan file: $($planFile.FullName)"
    $planContent = Get-Content $planFile.FullName -Raw -ErrorAction SilentlyContinue

    # Find unchecked items in the plan (- [ ] syntax)
    $uncheckedMatches = [regex]::Matches($planContent, "- \[ \] (.+)")
    Write-DebugLog "Found $($uncheckedMatches.Count) unchecked items"

    foreach ($match in $uncheckedMatches) {
        $itemText = $match.Groups[1].Value.Trim()

        # Check if item is marked as WAITING (blocked on user input)
        if ($itemText -match "^WAITING:") {
            $waitingItems += $itemText
        } else {
            $actionableItems += $itemText
        }
    }
    Write-DebugLog "Actionable items: $($actionableItems.Count), Waiting items: $($waitingItems.Count)"
} else {
    Write-DebugLog "No plan file found"
}

# If there are actionable (non-WAITING) items, block and provide guidance
if ($actionableItems.Count -gt 0) {
    $actionableList = $actionableItems | ForEach-Object { "  - $_" } | Out-String
    $waitingList = ""
    if ($waitingItems.Count -gt 0) {
        $waitingList = "`nItems waiting on user (these don't block):`n"
        $waitingList += ($waitingItems | ForEach-Object { "  - $_" } | Out-String)
    }

    $message = @"
PLAN HAS ACTIONABLE ITEMS - You have work that can be completed:

Actionable items (complete these or mark as WAITING):
$actionableList$waitingList
WHAT TO DO:
1. Complete the actionable items above, then check them off: - [x] item
2. If an item needs user input/decision, mark it as WAITING:
   Change: - [ ] Original task description
   To:     - [ ] WAITING: Original task description - what you need from user
3. Continue working on any unblocked items before stopping

HOW WAITING WORKS:
- WAITING items are blocked on user input and won't prevent stop
- Downstream tasks that depend on WAITING items are implicitly blocked
- When user provides input, remove WAITING prefix and continue

KEEP THE PLAN UPDATED:
- If you discovered new tasks during implementation, ADD them to the plan now
- The plan file is the source of truth - conversation context can be lost
- New tasks should be added as unchecked items: - [ ] New task description
- Related tasks can be grouped under existing phases or added as new sections
- Update the plan BEFORE trying to stop again

Plan file: $($planFile.FullName)
"@

    Add-Status("Plan has $($actionableItems.Count) actionable items, $($waitingItems.Count) waiting")
    Send-ClaudeContext -Message $message -Block $true
}

# If all unchecked items are WAITING, allow stop (waiting for user)
if ($waitingItems.Count -gt 0 -and $actionableItems.Count -eq 0) {
    $waitingList = $waitingItems | ForEach-Object { "  - $_" } | Out-String
    Add-Status("All remaining items are WAITING on user input:")
    Add-Status($waitingList)
    Add-Status("Allowing stop - waiting for user feedback")
    Exit-AllowStop
}

# DECISION 5: Run tests
Add-Status("Running tests...")
Write-DebugLog "Starting test execution"

$commandsFile = Join-Path $gitRoot ".claude/commands.json"
$testsRan = $false
$testsPassed = $false
$testOutput = ""

if (Test-Path $commandsFile) {
    Write-DebugLog "Found commands.json at $commandsFile"
    try {
        $commands = Get-Content $commandsFile -Raw | ConvertFrom-Json
        $testCmd = $commands.test.commands.default.cmd
        Write-DebugLog "Test command: $testCmd"

        if ($testCmd) {
            $testsRan = $true
            $originalDir = Get-Location
            Set-Location $gitRoot

            Write-DebugLog "Executing test command..."
            $testOutput = Invoke-Expression $testCmd 2>&1 | Out-String
            $testExitCode = $LASTEXITCODE
            Write-DebugLog "Test exit code: $testExitCode, output length: $($testOutput.Length)"

            Set-Location $originalDir

            if ($testExitCode -eq 0) {
                $testsPassed = $true
                Add-Status("Tests passed")
                Write-DebugLog "Tests passed"
            } else {
                Add-Status("Tests failed")
                Write-DebugLog "Tests failed"
            }
        } else {
            Add-Status("No test command configured in commands.json")
            Write-DebugLog "No test command configured"
        }
    } catch {
        Add-Status("Error parsing commands.json: $_")
        Write-DebugLog "Error parsing commands.json: $_"
    }
} else {
    # Fallback to ctest
    $buildDir = Join-Path $gitRoot "build"
    if (Test-Path $buildDir) {
        $testsRan = $true
        $originalDir = Get-Location
        Set-Location $gitRoot

        $testOutput = & ctest --test-dir $buildDir -C Debug --output-on-failure 2>&1 | Out-String
        $testExitCode = $LASTEXITCODE

        Set-Location $originalDir

        if ($testExitCode -eq 0) {
            $testsPassed = $true
            Add-Status("Tests passed")
        } else {
            Add-Status("Tests failed")
        }
    } else {
        Add-Status("No tests configured (no commands.json or build directory)")
    }
}

# Only block if tests actually ran and failed
if ($testsRan -and -not $testsPassed) {
    Write-DebugLog "Tests ran and failed - will block"
    # Extract just the failing test info (last 50 lines to avoid huge output)
    $testSummary = ($testOutput -split "`n" | Select-Object -Last 50) -join "`n"

    $message = @"
TESTS FAILED - Please fix the failing tests before creating a PR.

Test output (last 50 lines):
$testSummary

Run tests locally to see full output and fix the issues.
"@

    Send-ClaudeContext -Message $message -Block $true
}
Write-DebugLog "Passed test check (testsRan=$testsRan, testsPassed=$testsPassed)"

# If tests didn't run, proceed with warning
if (-not $testsRan) {
    Add-Status("Proceeding without tests (none configured)")
}

# DECISION 6: All checks passed - Create PR
Add-Status("All checks passed - creating PR...")

# Get the base branch (usually main or master)
$baseBranch = git remote show origin 2>$null | Select-String "HEAD branch:" | ForEach-Object { ($_ -split ":")[1].Trim() }
if (-not $baseBranch) {
    $baseBranch = "main"
}

# Get commit history for PR body
$commits = git log "$baseBranch..HEAD" --oneline 2>$null
$commitList = ($commits | ForEach-Object { "- $_" }) -join "`n"

# Extract title from plan or branch name
$prTitle = ""
if ($planFile -and $planContent) {
    if ($planContent -match "(?m)^#\s+(.+?)[\r\n]") {
        $prTitle = $Matches[1].Trim()
        # Remove "Plan:" prefix if present
        $prTitle = $prTitle -replace "^Plan:\s*", ""
    }
}

if (-not $prTitle) {
    # Fall back to branch name
    $prTitle = $currentBranch -replace "^(feature|fix|bugfix)/", "" -replace "-", " "
    $prTitle = (Get-Culture).TextInfo.ToTitleCase($prTitle)
}

# Determine PR type prefix
$prPrefix = "Implement"
if ($currentBranch -match "^fix/") {
    $prPrefix = "Fix"
} elseif ($currentBranch -match "^bugfix/") {
    $prPrefix = "Fix"
}

$prTitle = "${prPrefix}: $prTitle"

# Create PR body (no @claude mention - local review will happen via stop hook)
$prBody = @"
## Summary
$commitList

## Test Results
All tests passing.

## Review
Self-review will be posted by Claude via GitHub API before stop is allowed.

---
Generated with Claude Code
"@

# Push branch first
Add-Status("Pushing branch to origin...")
git push -u origin HEAD 2>&1 | Out-Null

if ($LASTEXITCODE -ne 0) {
    $message = "Failed to push branch to origin. Please check your git remote configuration and try again."
    Send-ClaudeContext -Message $message -Block $true
}

# Create PR
Add-Status("Creating PR...")

$prResult = gh pr create --title "$prTitle" --body "$prBody" --base "$baseBranch" 2>&1

if ($LASTEXITCODE -eq 0) {
    $prUrl = $prResult | Select-String -Pattern "https://github.com" | ForEach-Object { $_.Line }

    Add-Status("=== PR Created Successfully ===")
    Add-Status("URL: $prUrl")
    Add-Status("Now triggering self-review...")

    $message = @"
PR CREATED SUCCESSFULLY: $prUrl

The PR has been created. Now you need to perform a self-review before stopping:

1. The Stop hook will run again when you try to stop
2. It will detect that no self-review exists yet
3. It will block and request you to review the PR using GitHub APIs
4. After posting your review, you can stop (PR will be waiting for user approval)

Please try to stop again now to trigger the self-review flow.
"@

    Send-ClaudeContext -Message $message -Block $true
} else {
    $message = @"
FAILED TO CREATE PR: $prResult

Please create the PR manually:
1. Push: git push -u origin HEAD
2. Create PR: gh pr create --title "$prTitle" --base "$baseBranch"
3. Add @claude mention in the PR body for review
"@

    Send-ClaudeContext -Message $message -Block $true
}
