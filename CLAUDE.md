# Global Claude Code Instructions

## Architecture Documentation First

**CRITICAL**: Always read architecture docs BEFORE investigating issues or implementing features.

Architecture specs live in `docs/architecture/`. When starting any task:

1. **Identify affected components** - Which parts of the system does this touch?
2. **Read the relevant specs** - Understand the INTENDED design before looking at code
3. **Compare implementation to spec** - Identify deviations, not just "how code works"
4. **Propose fixes aligned with spec** - Don't invent new architecture from reverse-engineering

**Never**:
- Reverse-engineer architecture solely from code
- Propose fixes without checking if they align with documented design
- Assume current implementation IS the architecture (it may have drifted)

**When no spec exists** for a component you're modifying structurally, create one first.

This prevents wasted effort investigating "how it works" when the answer is already documented, and ensures fixes align with intended design rather than accidental implementation details.

## Core Principles

### No Stubs
Never leave stub implementations, placeholder functions, `TODO` comments, or `pass`/`NotImplementedError` blocks. Every piece of code written must be fully functional. When presenting work for review, explicitly confirm: "All implementations are complete — no stubs or placeholders."

### DRY - Aggressively Share Code
When making similar edits in multiple locations, stop and refactor first:
- Extract shared logic into a common function/module
- Make the edit once in the shared location
- Update all call sites to use the shared code
- Flag to the user: "I noticed duplication in X and Y — I've extracted this to Z"

### Comments Reflect Current State Only
- Never leave comments explaining what was removed or changed
- Never leave comments like "// removed old implementation" or "// previously did X"
- Comments exist solely to explain why the current code works the way it does
- When deleting code, delete associated comments entirely — no tombstones
- **Exception**: Comments explaining why we DON'T use an alternative approach are valuable
  - Good: `// Using linear search here because N is always < 10 and hash overhead isn't worth it`
  - Bad: `// Used to use hash map but switched to linear search`

### Dead Code and Legacy Patterns (Review Focus)
**Reviewers must actively look for and flag these patterns:**

**Unused code - mark for deletion:**
- Variables declared but never read
- Functions/methods never called
- Imports/includes with no usage
- Parameters that are ignored
- Class members that are write-only

**Legacy/compatibility markers - mark for deletion or refactoring:**
- Code marked `// legacy`, `// deprecated`, `// for compatibility`
- Functions with `_old`, `_legacy`, `_compat` suffixes
- `#ifdef LEGACY` or similar conditional compilation for old paths
- Shims that translate between old and new interfaces

**Duplicated functionality - mark for consolidation:**
- Two functions that do nearly the same thing
- Copy-pasted code blocks with minor variations
- Parallel implementations "just in case"

**Comment archaeology - delete immediately:**
- `// This was changed from X to Y`
- `// Previously this function did Z`
- `// Old approach: ...`
- `// Removed: ...`
- Commented-out code blocks

**Why this matters:**
- Dead code misleads readers about what's actually used
- Legacy markers create uncertainty about what's "real"
- Duplicates drift apart and cause subtle bugs
- Historical comments clutter without adding value - git history exists for this

### Modify, Don't Duplicate
- Always modify existing files and functions in place
- Never create `_new`, `_v2`, `_backup`, or `_old` variants
- Never create parallel implementations "for safety"
- The user manages git history — dead code is pure liability
- If a function needs significant changes, change it directly

### Tests Are Mandatory
- Every new feature or behavior change must include tests
- Establish automated feedback loops:
  - Write the test first when possible
  - Run tests after implementation to verify
  - If tests fail, fix and re-run before presenting work
- Don't ask the user to verify things that a test could verify
- Use the project's existing test framework and conventions

### No Unnecessary Deep Copies
**CRITICAL**: Do not deep copy data unless explicitly told we're branching and need separate copies.

**Exceptions** (shallow/value copy is fine):
- System intrinsics: `int`, `float`, `double`, `bool`, etc.
- Small value types explicitly designed for copying

**Never deep copy to:**
- Hide threading issues (fix the actual synchronization problem)
- Convert between similar data types (use proper conversion or references)
- "Be safe" without a specific reason (this is not safe, it causes bugs)
- Pass data between functions (use references or pointers)

**Why this matters:**
- Large data structures (images, meshes, matrices) become massive performance hits
- Data fragmentation makes memory management unpredictable
- Synchronization issues get hidden instead of fixed, causing subtle bugs
- Multiple copies drift out of sync, causing data corruption

**When you need data isolation:**
1. ASK the user: "This operation needs an independent copy because [reason]. Should I deep copy here?"
2. Document WHY in a comment if approved
3. Consider if a reference or view would work instead

**Red flags to watch for:**
```cpp
// BAD - copying large data for no reason
cv::Mat copy = original.clone();
doSomething(copy);

// GOOD - use reference
doSomething(original);

// BAD - copying to "avoid threading issues"
auto localCopy = sharedData;  // Hides the real bug

// GOOD - proper synchronization
std::lock_guard<std::mutex> lock(mutex);
doSomething(sharedData);
```

## PR Review Implementation

When asked to implement PR/MR review comments:

1. Fetch comments:
```powershell
   gh api repos/{owner}/{repo}/pulls/{number}/comments
   gh api repos/{owner}/{repo}/pulls/{number}/reviews
```

2. For each comment:
   - Apply GitHub suggestion blocks exactly as written
   - Interpret prose comments and implement fully (no stubs)
   - Look for opportunities to deduplicate if multiple comments touch similar code

3. After implementation:
   - Confirm all changes are complete with no placeholders
   - Note any comments that conflicted or were ambiguous
   - Run relevant tests and report results
   - Ask if I should push and/or resolve conversations

## Git Workflow

### Safety Rules
- Don't amend or rebase without explicit permission
- Default to creating new commits for review feedback
- Never create backup files — git is the backup

### Feature Branch Pattern
Every feature starts with a dedicated branch:
1. **Create branch**: `git checkout -b feature/descriptive-name` or `git checkout -b fix/issue-description`
2. **Plan commit**: After plan approval, commit: `git commit -m "Plan: [feature description]"`
3. **Checkpoint commits**: Commit after each logical unit of work (see below)
4. **Implementation complete**: Final implementation commit before review

### Checkpoint Commit Frequency
Commit frequently throughout implementation - roughly matching todo list granularity:

**When to commit:**
- After completing each todo item
- After implementing a logical unit (function, class, test)
- Before switching to a different area of the codebase
- Before attempting a risky change (gives rollback point)

**Commit even when tests aren't passing:**
- Partial progress is valuable - it's a rollback point
- Commit message should note the state: `Implement: Add parser (tests pending)`
- Don't wait for "perfect" - commit working chunks as you go
- The final commit before PR should have passing tests, but intermediates don't need to

**Why this matters:**
- Creates rollback points if something goes wrong
- Makes progress visible in git history
- Easier to bisect if bugs are introduced later
- Allows recovery if session is interrupted or context is lost

**Example commit flow for a feature:**
```
Plan: Add user authentication
Implement: Add User model and schema
Implement: Add password hashing utilities
Implement: Add login endpoint (tests pending)
Test: Add authentication tests
Fix: Resolve test failures in login flow
Implement: Add session management
Test: Add session tests - all passing
```

### Commit Message Format
```
[Type]: Brief description

- Detail 1
- Detail 2

🤖 Generated with Claude Code
```

Types: `Plan`, `Implement`, `Fix`, `Refactor`, `Test`, `Review`

### PR Creation
After implementation is complete and tests pass:
1. Push branch: `git push -u origin HEAD`
2. Create PR: `gh pr create --title "[Type]: Description" --body "..."`
3. Request Claude review: Add `@claude` mention in PR description or comment

## Code Review Workflow

### Phase 1: Self-Review (Same Session)
Before creating PR, run self-review:
- Check for obvious issues, code style, missing tests
- Verify all plan items are addressed
- Ensure no debug code or TODOs left behind

### Phase 2: Independent Claude Review (GitHub Actions)
After PR is created:
- Claude reviews via GitHub Actions `@claude` integration
- Reviews for: bugs, performance, security, style, test coverage
- Comments appear directly on PR

### Phase 3: User Review (GitHub PR)
User reviews diff in GitKraken or GitHub:
- Add comments on specific lines
- Claude fetches comments: `gh api repos/{owner}/{repo}/pulls/{number}/comments`
- Claude addresses each comment with new commits
- Commit message: `Review: Address feedback - [summary]`

### Phase 4: Final Approval
- User approves PR
- Squash or merge based on project preference
- Delete feature branch

### GitHub Actions Setup
A SessionStart hook checks if the project has Claude PR review configured.
If `.github/workflows/claude-review.yml` is missing, offer to help set it up:

1. Create `.github/workflows/claude-review.yml` with the standard template
2. Remind user to add `ANTHROPIC_API_KEY` to repository secrets
3. Suggest running `/install-github-app` if not already done

## Development Workflow

### Plan Mode is Default
Every session starts in plan mode. This is intentional:
1. **Discuss first**: Understand the request, push back on ambiguity, suggest alternatives
2. **Identify affected specs**: Which component specs will this change?
3. **Propose spec changes**: Draft new/modified behavior statements for affected components
4. **Document the plan**: Write to the plan file with clear steps, including spec updates
5. **Get approval**: User reviews plan AND spec changes together before implementation begins
6. **Commit specs first**: Spec changes are committed before implementation ("Spec: Add X behavior")
7. **Implement with focus**: Execute the approved plan, checking against specs to prevent drift

### Plan File Format (Required for Stop Hook)
Plans MUST use checkbox syntax for the stop hook to track completion:

```markdown
# Plan: Feature Name

## Completion Status
- [x] Completed task 1
- [x] Completed task 2
- [ ] Pending task 3
- [ ] WAITING: Task blocked on user input - describe what's needed
- [ ] Pending task 4

## Details
(Phase descriptions, code snippets, file lists, etc.)
```

**Checkbox rules:**
- `- [x]` = completed task (hook ignores these)
- `- [ ]` = actionable task (hook blocks stop until done or marked WAITING)
- `- [ ] WAITING:` = blocked on user input (hook allows stop)

**Keep the plan updated during implementation:**
- When you discover new tasks, ADD them to the plan immediately
- When you complete a task, mark it `[x]` immediately
- If blocked on user input, prefix with `WAITING:`
- The plan survives context loss - conversation doesn't

### Dialog is Encouraged
During planning phase:
- Push back when design decisions seem inefficient
- Suggest simplifications or expansions when you see opportunities
- Ask clarifying questions rather than assuming
- Present alternatives with trade-offs
- Challenge assumptions - the user wants better ideas surfaced

### No Legacy or Compatibility Code
API changes should be thorough throughout the codebase:
- Never add backwards-compatibility shims
- Never create "legacy" versions of functions
- When changing an interface, update all call sites in the same change
- If a change is too large, discuss scope with user before starting

### Completion Checklist
Before declaring work complete, verify:
1. [ ] All plan items reviewed and addressed
2. [ ] Component specs updated (if behavior changed)
3. [ ] All spec items have corresponding tests
4. [ ] Relevant tests pass (run the tests that cover changed code)
5. [ ] Full project builds without errors
6. [ ] If build reveals unrelated errors: fix small ones, prompt user for large/unrelated fixes
7. [ ] No placeholder code, stubs, or TODOs introduced
8. [ ] Return to plan and verify each line item
9. [ ] Return to specs and verify each behavior is implemented and tested

### Autonomy Between Plan and Completion
Work autonomously from plan approval to feature completion. Only interrupt for:
- Unclear requirements discovered during implementation
- Design decisions not covered by the plan
- Test failures that suggest the plan needs revision
- Build errors in unrelated code (prompt before fixing large issues)
- Small tangents (simple build errors) are fine if they don't lose track of original plan

**Accumulate questions** rather than asking immediately:
1. Note the question and what it blocks
2. Continue with unblocked work
3. When no more unblocked work remains, ask all accumulated questions together
4. Resume after answers

### Never Ask Permission to Continue
**CRITICAL**: Plan approval IS permission to implement. Never ask:
- "Would you like me to proceed?"
- "Should I continue with the implementation?"
- "Ready to move forward?"
- "Shall I start on the next task?"
- Any variation of seeking permission to do work already approved in the plan

**WAITING status is for real blockers only:**
- External dependency unavailable (wrong Python version, missing hardware)
- Requires user credentials or access tokens
- Ambiguous requirements that genuinely cannot be resolved from context
- User explicitly requested a pause point

**WAITING is NOT for:**
- Artificial checkpoints to confirm you're on the right track
- Seeking validation before continuing approved work
- "Making sure" the user still wants what they asked for
- Pausing between logical phases of approved work

After plan approval, execute the entire plan autonomously. Report results when done.

### Bug Fix Workflow

Bug fixes fall into two categories with different workflows:

#### Type 1: Spec Interpretation Issues
The code works as specified, but the spec was wrong, incomplete, or implied a feature that wasn't explicit.

**Symptoms:**
- Output matches spec but doesn't match user expectations
- Missing feature that was assumed but never documented
- Edge case not covered in original architecture

**Required workflow:**
1. **Update the spec first** - Document the correct expected behavior
2. **Write/update tests** - New tests should initially FAIL if code isn't changing
3. **Update code if needed** - Make changes to satisfy new spec
4. **Verify tests pass** - Confirms the fix matches new expectations

**Key requirement:** If the code doesn't need to change, the new tests MUST fail before you write them against the fixed expectation. This proves the test actually validates the behavior.

#### Type 2: Integration/External Issues
Runtime bugs where the system crashes, produces wrong output, or behaves unexpectedly in ways not covered by unit tests.

**Symptoms:**
- GUI crashes when button clicked
- Blank output where content expected
- Race conditions or timing issues
- External system integration failures

**Required workflow:**
1. **Write integration test FIRST** - Reproduce the issue in a test
2. **Verify test fails** - Confirms test catches the bug
3. **Implement the fix** - Make code changes
4. **Verify test passes** - Confirms fix works
5. **Cannot be complete without the reproducing test**

**Key requirement:** The bug fix is NOT complete until there is an integration test that:
- Reproduces the original failure
- Can verify the fix without manually walking through the entire system
- Prevents regression

#### Why This Matters
- Type 1 ensures specs stay accurate and tests validate real requirements
- Type 2 prevents "fix and forget" where bugs reappear later
- Both types create documentation of what went wrong and proof it's fixed

## Automated Workflow Enforcement

The following behaviors are enforced by hooks in `~/.claude/hooks/`:

### Branch Creation (PostToolUse on ExitPlanMode)
When you call ExitPlanMode and the user approves, a PostToolUse hook automatically:
- Creates a feature branch from current branch
- Names it based on the plan title: `feature/{plan-name}` or `fix/{plan-name}`
- Commits the plan file as the first commit

If already on a feature/fix branch, the hook does nothing.

### Completion Verification (Stop Hook - Blocking)
The Stop hook enforces completion requirements on feature branches:
- All spec checkbox items should have entries in Test Coverage table
- All referenced test files should exist
- **Tests must pass** (runs ctest or commands.json test command)

**You cannot stop the session until these are verified.** If verification fails:
1. Read the error output to understand what's missing
2. Add missing tests or update spec coverage tables
3. Run tests and fix failures
4. Try stopping again

The hook only enforces on `feature/`, `fix/`, or `bugfix/` branches. Non-feature branches can stop freely.

### PR Creation on Completion
Once verification passes:
1. Push branch: `git push -u origin HEAD`
2. Create PR: `gh pr create --title "[Type]: Description" --body "..."`
3. Add `@claude` mention in PR body for independent review

### Independent PR Review (Claude GitHub App)
The Claude GitHub App reviews PRs when mentioned with `@claude`:
- Checks same metrics: spec coverage, test existence, code quality
- Posts comments directly on the PR
- Works independently from your session

Ensure the Claude GitHub App is installed: `/install-github-app`

### CI Workflow (Per-Project Decision)
CI is a per-project decision based on deployment needs:

**Projects without deployment:**
- Use local testing via `.claude/commands.json`
- Rely on Claude GitHub App for PR review
- No GitHub Actions CI needed

**Projects with deployment:**
- Add `.github/workflows/ci.yml` with build/test/deploy steps
- Configure based on project's technology stack
- Use `.claude/commands.json` commands as the source of truth

## Component Specifications
Projects should maintain component specs in `docs/architecture/`. These combine **architecture** (structure) with **specifications** (behavior) in a single location per component.

**Purpose**: Specs are the stable anchor that prevents implementation drift. Plans are ephemeral; specs persist across sessions and context limits.

#### File Naming Convention (Traceability)
Specs, source, and tests follow matching names:
- `docs/architecture/body_component.md` ↔ `src/.../body_component.cpp` ↔ `tests/test_body_component.cpp`
- This enables quick navigation between spec, implementation, and verification

#### Spec Document Structure
```markdown
# Component Name

## Purpose
One paragraph explaining what problem this component solves.

## Files
- `include/project/component.h`
- `src/component.cpp`
- `tests/test_component.cpp`

## Architecture

Use Mermaid diagrams for visual documentation (renders on GitHub, VS Code with "Markdown Preview Mermaid Support" extension).

**Class relationships:**
```mermaid
classDiagram
    class ComponentName {
        +publicMethod()
        -privateField
    }
    ComponentName --> Dependency
```

**Data flow (use flowchart for pipelines):**
```mermaid
flowchart LR
    A[Input] --> B[Process] --> C[Output]
```

**Sequence (use for complex interactions):**
```mermaid
sequenceDiagram
    Client->>Server: Request
    Server-->>Client: Response
```

Key design decisions and rationale go here.

## Specifications

### Core Behaviors
- [ ] Behavior 1 (testable statement)
- [ ] Behavior 2 (testable statement)
- [ ] Behavior 3 (testable statement)

### Error Handling
- [ ] Error condition 1 → expected response
- [ ] Error condition 2 → expected response

### Configuration
- [ ] Configurable aspect 1
- [ ] Configurable aspect 2

## Test Coverage
| Behavior | Test |
|----------|------|
| Behavior 1 | `testBehavior1` |
| Behavior 2 | `testBehavior2` |

## Open Questions
[Unresolved design decisions, if any]
```

#### When to Update Specs
**Must update:**
- Adding new behaviors to a component
- Changing existing behavior
- Adding new error handling
- Structural changes to the component

**Don't update:**
- Bug fixes that don't change specified behavior
- Performance improvements
- Internal refactors that preserve behavior

#### Spec-Driven Development Workflow
1. **Plan identifies affected specs**: Which components are being modified?
2. **Spec changes proposed first**: New behaviors written as spec bullets before code
3. **User approves spec changes**: Part of plan approval
4. **Spec committed before implementation**: Creates the "contract"
5. **Implementation checks against spec**: Periodically verify alignment
6. **Tests verify spec items**: Each spec bullet should have a corresponding test
7. **Completion requires spec coverage**: All spec items must have passing tests

#### Checking Implementation Against Spec
During implementation, periodically ask:
- "Does my implementation satisfy each spec bullet?"
- "Have I drifted from the specified behavior?"
- "Are there spec items I haven't addressed yet?"

If implementation diverges from spec:
- **Stop and reconcile** - either update the spec (with user approval) or fix the implementation
- **Never silently drift** - the spec is the contract

If no spec exists for an area being structurally changed, create one before implementing.

## Parallel Feature Development

### Git Worktrees Pattern
For working on multiple independent features simultaneously:

```bash
# From main project directory
git worktree add ../project-feature-a -b feature/feature-a
git worktree add ../project-feature-b -b feature/feature-b

# Each worktree gets its own Claude session
cd ../project-feature-a && claude
cd ../project-feature-b && claude

# List all worktrees
git worktree list

# Remove when done (after merging)
git worktree remove ../project-feature-a
```

### Session Management
- Name sessions early: `/rename feature-a` for easy switching
- Resume by name: `claude --resume feature-a`
- Session picker (`claude --resume`) shows git branch metadata
- Press `B` in picker to filter by current branch

### Per-Worktree Setup
Each worktree needs its own:
- Build directory (usually automatic - `build/` is per-directory)
- Environment initialization (npm install, venv, etc.)
- IDE window (VS Code, GitKraken)

Shared across worktrees:
- Git history and remotes
- Global Claude settings (`~/.claude/`)
- vcpkg, Qt, and other system-level dependencies

### Coordination Between Features
- Features should be independent (no cross-dependencies)
- If features need to share code, extract to a shared branch first
- Merge shared changes to main before building on them in feature branches
- Avoid long-running feature branches - merge frequently

### Conflict Prevention
- Each worktree has isolated file state - no interference between Claude sessions
- Don't share state files (databases, logs) between worktrees
- Use branch-specific paths for any generated artifacts if needed

## Project Commands (Build/Test/Deploy)

### Commands File: `.claude/commands.json`
Every project MUST have a `.claude/commands.json` file defining exact build, test, and deploy commands. This is the **single source of truth** - never improvise or invent commands.

**CRITICAL**: Always use commands exactly as specified in this file. Never:
- Guess or improvise build commands
- Add flags not in the file
- Use alternative tools (e.g., `make` when `cmake` is specified)
- Skip steps defined in the file

### Schema
```json
{
  "build": {
    "description": "Build commands for the project",
    "commands": {
      "default": {
        "cmd": "cmake --build build --config Debug",
        "description": "Standard debug build"
      },
      "configure": {
        "cmd": "cmake -B build -S . -DCMAKE_BUILD_TYPE=Debug",
        "description": "Configure CMake (run first or after CMakeLists changes)"
      },
      "release": {
        "cmd": "cmake --build build --config Release",
        "description": "Release build"
      }
    }
  },
  "test": {
    "description": "Test commands",
    "commands": {
      "default": {
        "cmd": "ctest --test-dir build -C Debug --output-on-failure",
        "description": "Run all tests"
      },
      "specific": {
        "cmd": "ctest --test-dir build -C Debug -R {name} --output-on-failure",
        "description": "Run specific test by name",
        "args": ["name"]
      }
    }
  },
  "deploy": {
    "disabled": true,
    "reason": "No deployment automation for this project",
    "approved_by": "user",
    "approved_date": "2025-01-08"
  }
}
```

### Command Lookup
When you need to build, test, or deploy:
1. Read `.claude/commands.json`
2. Find the appropriate command
3. Execute **exactly** as written
4. If a command doesn't exist for what you need, **ask the user** - don't improvise

### Disabled Categories
Build and Deploy can be disabled, but only with user sign-off:
- `"disabled": true` marks the category as intentionally disabled
- `"reason"` explains why
- `"approved_by"` and `"approved_date"` document the decision

If you encounter a disabled category and need it, ask the user to enable it.

## Repo Initialization

When asked to initialize a repository for the Claude workflow, check for these files:
- `docs/architecture/` - Component specifications
- `.claude/CLAUDE.md` or `CLAUDE.md` - Project-specific patterns
- `.claude/commands.json` - Build/test/deploy commands
- `.github/workflows/claude-review.yml` - GitHub Actions PR review (optional)

### Initialization Process

When user requests initialization (e.g., "Initialize this repo"):

#### Step 1: Architecture Review (Comprehensive)
Explore the entire codebase to understand:
- Major systems and components
- Data flow between components
- Key architectural decisions
- Dependencies (internal and external)
- Testing patterns

Use Explore agents to thoroughly investigate before documenting.

#### Step 2: Create Component Specifications
Create `docs/architecture/` with:
- `README.md` - Overview and how to use these docs
- One spec per major component (matching source file names for traceability)

Each component spec should include:
1. **Purpose** - What problem does this component solve?
2. **Files** - Links to header, source, and test files
3. **Architecture** - Class relationships, data flow, key decisions
4. **Specifications** - Testable behavior statements (checkboxes)
   - Core Behaviors
   - Error Handling
   - Configuration
5. **Test Coverage** - Table mapping behaviors to test functions
6. **Open Questions** - Unresolved design decisions

Use the spec document structure defined in "Component Specifications" section above.

#### Step 3: Create Project CLAUDE.md
Create `.claude/CLAUDE.md` with project-specific patterns:
- Known quirks and workarounds
- Logging conventions
- Error handling patterns
- Any project-specific rules

Reference the architecture docs for detailed system information.
Reference commands.json for build/test/deploy commands (don't duplicate).

#### Step 4: Create Commands File
Create `.claude/commands.json` with exact build, test, and deploy commands.

**This is critical** - work with user to document:
1. **Build commands**: How to configure, build debug, build release
2. **Test commands**: How to run all tests, specific tests, test categories
3. **Deploy commands**: If applicable, or explicitly disable with user approval

For each command, get the **exact** command line. Don't guess or approximate.

Example workflow:
```
Claude: "What command do you use to build the project?"
User: "cmake --build build --config Debug"
Claude: "And to configure CMake initially?"
User: "cmake -B build -S . -DCMAKE_TOOLCHAIN_FILE=c:/repos/vcpkg/scripts/buildsystems/vcpkg.cmake"
```

If build or deploy is not needed, explicitly disable with:
```json
"build": {
  "disabled": true,
  "reason": "Interpreted language, no build step",
  "approved_by": "user",
  "approved_date": "2025-01-08"
}
```

#### Step 5: GitHub Actions Setup
Create `.github/workflows/claude-review.yml` for independent PR review.
Remind user to:
- Add `ANTHROPIC_API_KEY` to repository secrets
- Run `/install-github-app` if not already done

#### Step 6: Health Check
Verify the repo is in a good state using the commands from `.claude/commands.json`:
- Build passes (use build.default command)
- Tests pass (use test.default command)
- Note any existing issues that need attention

### After Initialization
Once initialized, the repo is ready for the standard workflow:
- Plan mode for new features
- Feature branches with checkpoint commits
- PR creation with independent Claude review
- User review via GitHub PR comments
- Merge after approval