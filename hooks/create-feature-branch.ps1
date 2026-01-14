# PostToolUse hook for ExitPlanMode
# Creates a feature branch and commits the plan file when plan is approved
#
# Input: JSON via stdin from PostToolUse
# {
#   "tool_name": "ExitPlanMode",
#   "tool_input": {},
#   "tool_output": "...",
#   "session_id": "...",
#   "transcript_path": "..."
# }

param()

$ErrorActionPreference = "SilentlyContinue"

# Read JSON input (ignore if not available)
try {
    $inputJson = $input | Out-String
    if ($inputJson) {
        $hookInput = $inputJson | ConvertFrom-Json
    }
} catch {
    # Ignore JSON parsing errors
}

# Check if in a git repo
$gitRoot = git rev-parse --show-toplevel 2>$null
if (-not $gitRoot) {
    exit 0  # Not in git repo, skip silently
}

# Check current branch
$currentBranch = git branch --show-current 2>$null
if ($currentBranch -match "^(feature|fix|bugfix)/") {
    # Already on a feature branch, skip
    Write-Output "Already on feature branch: $currentBranch"
    exit 0
}

# Find the plan file (look for most recently modified .md in plans directory)
$plansDir = Join-Path $env:USERPROFILE ".claude/plans"
if (-not (Test-Path $plansDir)) {
    Write-Output "No plans directory found, skipping branch creation"
    exit 0
}

$planFile = Get-ChildItem -Path $plansDir -Filter "*.md" -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending |
    Select-Object -First 1

if (-not $planFile) {
    Write-Output "No plan file found, skipping branch creation"
    exit 0
}

# Extract title from plan file (first # heading)
$content = Get-Content $planFile.FullName -Raw -ErrorAction SilentlyContinue
if (-not $content) {
    Write-Output "Could not read plan file, skipping branch creation"
    exit 0
}

$title = $null
if ($content -match "(?m)^#\s+(.+?)[\r\n]") {
    $title = $Matches[1].Trim()
} else {
    $title = $planFile.BaseName
}

# Sanitize for branch name
$branchName = $title -replace "[^a-zA-Z0-9\s-]", "" -replace "\s+", "-" -replace "-+", "-"
$branchName = $branchName.ToLower().Trim("-")
if ($branchName.Length -gt 50) {
    $branchName = $branchName.Substring(0, 50).Trim("-")
}

# Determine prefix (feature or fix based on keywords)
$prefix = "feature"
if ($title -match "fix|bug|issue|error|crash") {
    $prefix = "fix"
}

$fullBranchName = "$prefix/$branchName"

# Create and switch to branch
$branchResult = git checkout -b $fullBranchName 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Output "Failed to create branch: $branchResult"
    exit 0  # Don't block on failure
}

Write-Output "Created branch: $fullBranchName"
Write-Output "Starting branch: $currentBranch"

# Commit the plan file as first commit
git add $planFile.FullName 2>$null

$commitMessage = @"
Plan: $title

Approved plan for this feature branch.

Co-Authored-By: Claude Opus 4.5 <noreply@anthropic.com>
"@

git commit -m $commitMessage 2>$null

if ($LASTEXITCODE -eq 0) {
    Write-Output "Committed plan file: $($planFile.Name)"
} else {
    Write-Output "Note: Plan file not committed (may already be committed or no changes)"
}

# Output JSON for Claude's context
$output = @{
    hookSpecificOutput = @{
        hookEventName = "PostToolUse"
        additionalContext = "Feature branch '$fullBranchName' created from '$currentBranch'. Plan committed. Begin implementation."
    }
}
$output | ConvertTo-Json -Compress

exit 0
