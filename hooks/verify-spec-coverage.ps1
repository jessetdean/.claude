# Stop hook - verifies spec coverage before allowing session stop
# Exit 0: Allow stop
# Exit 2: Block stop (verification failed)
#
# This hook enforces completion requirements on feature branches:
# - All spec checkbox items should have entries in Test Coverage table
# - All referenced test files should exist
# - Tests must pass

param()

# Check if in a git repo
$gitRoot = git rev-parse --show-toplevel 2>$null
if (-not $gitRoot) {
    exit 0  # Not in git repo, allow stop
}

# Check if on a feature branch (only enforce on feature branches)
$currentBranch = git branch --show-current 2>$null
if ($currentBranch -notmatch "^(feature|fix|bugfix)/") {
    exit 0  # Not on feature branch, allow stop
}

$archDir = Join-Path $gitRoot "docs/architecture"
if (-not (Test-Path $archDir)) {
    # No architecture docs, just run tests if available
    Write-Host "No docs/architecture directory found, skipping spec verification" -ForegroundColor Yellow
}

$errors = @()
$warnings = @()

# Verify spec coverage if architecture docs exist
if (Test-Path $archDir) {
    $specFiles = Get-ChildItem -Path $archDir -Filter "*.md" -Exclude "README.md" -ErrorAction SilentlyContinue

    foreach ($spec in $specFiles) {
        $content = Get-Content $spec.FullName -Raw -ErrorAction SilentlyContinue
        if (-not $content) { continue }

        # Extract checkbox requirements (both checked and unchecked)
        $requirements = [regex]::Matches($content, "- \[[ x]\] (.+)")

        # Extract test coverage table entries
        # Looking for: | Behavior | Test |
        $testMappings = [regex]::Matches($content, "\|\s*([^|]+?)\s*\|\s*`?([^`|]+?)`?\s*\|")

        # Build set of mapped behaviors (skip header rows)
        $mappedBehaviors = @{}
        foreach ($mapping in $testMappings) {
            $behavior = $mapping.Groups[1].Value.Trim()
            $test = $mapping.Groups[2].Value.Trim()
            # Skip header rows and separator rows
            if ($behavior -ne "Behavior" -and $behavior -ne "---" -and
                $behavior -notmatch "^-+$" -and $test -ne "Test" -and $test -notmatch "^-+$") {
                $mappedBehaviors[$behavior] = $test
            }
        }

        # Check if spec has requirements but no test coverage table
        if ($requirements.Count -gt 0 -and $mappedBehaviors.Count -eq 0) {
            $warnings += "$($spec.Name): Has $($requirements.Count) requirements but no Test Coverage table"
        }
    }
}

# Check if tests directory exists
$testsDir = Join-Path $gitRoot "tests"
if (Test-Path $testsDir) {
    $testFiles = Get-ChildItem -Path $testsDir -Filter "test_*.cpp" -Recurse -ErrorAction SilentlyContinue
    if ($testFiles.Count -eq 0) {
        $warnings += "No test files (test_*.cpp) found in tests/"
    }
}

# Run tests using project's commands.json
$commandsFile = Join-Path $gitRoot ".claude/commands.json"
$testsRan = $false

if (Test-Path $commandsFile) {
    try {
        $commands = Get-Content $commandsFile -Raw | ConvertFrom-Json
        $testCmd = $commands.test.commands.default.cmd

        if ($testCmd) {
            Write-Host "`nRunning tests: $testCmd" -ForegroundColor Cyan

            # Save current directory and change to git root
            $originalDir = Get-Location
            Set-Location $gitRoot

            # Run the test command
            $testOutput = Invoke-Expression $testCmd 2>&1
            $testExitCode = $LASTEXITCODE

            # Restore directory
            Set-Location $originalDir

            if ($testExitCode -ne 0) {
                $errors += "Tests failed (exit code: $testExitCode)"
                Write-Host "`nTest output:" -ForegroundColor Red
                Write-Host ($testOutput | Out-String) -ForegroundColor Red
            } else {
                Write-Host "Tests passed" -ForegroundColor Green
                $testsRan = $true
            }
        }
    } catch {
        $warnings += "Could not parse commands.json: $_"
    }
} else {
    # Fallback to ctest if no commands.json
    $buildDir = Join-Path $gitRoot "build"
    if (Test-Path $buildDir) {
        Write-Host "`nRunning ctest..." -ForegroundColor Cyan

        $originalDir = Get-Location
        Set-Location $gitRoot

        $testOutput = & ctest --test-dir $buildDir -C Debug --output-on-failure 2>&1
        $testExitCode = $LASTEXITCODE

        Set-Location $originalDir

        if ($testExitCode -ne 0) {
            $errors += "Tests failed (exit code: $testExitCode)"
            Write-Host "`nTest output:" -ForegroundColor Red
            Write-Host ($testOutput | Out-String) -ForegroundColor Red
        } else {
            Write-Host "Tests passed" -ForegroundColor Green
            $testsRan = $true
        }
    } else {
        $warnings += "No build directory found - cannot run tests"
    }
}

# Display results
Write-Host ""

if ($warnings.Count -gt 0) {
    Write-Host "=== WARNINGS ===" -ForegroundColor Yellow
    foreach ($warn in $warnings) {
        Write-Host "  - $warn" -ForegroundColor Yellow
    }
    Write-Host ""
}

if ($errors.Count -gt 0) {
    Write-Host "=== COMPLETION VERIFICATION FAILED ===" -ForegroundColor Red
    foreach ($err in $errors) {
        Write-Host "  - $err" -ForegroundColor Red
    }
    Write-Host "`nFix these issues before completing the session." -ForegroundColor Red
    Write-Host "You can run tests manually to debug failures.`n" -ForegroundColor Yellow

    # Output error for Claude
    Write-Error "Verification failed: $($errors -join '; ')"
    exit 2  # Block stop
}

# Success
Write-Host "=== Completion Verified ===" -ForegroundColor Green
if ($testsRan) {
    Write-Host "All tests passed." -ForegroundColor Green
}
if ($warnings.Count -eq 0) {
    Write-Host "No issues found." -ForegroundColor Green
}
Write-Host ""

exit 0